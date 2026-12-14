require "json_matchers/adapters/base"

module JsonMatchers
  module Adapters
    # Validates with the `json_schemer` gem (https://github.com/davishmcclurg/json_schemer),
    # which implements JSON Schema drafts 4, 6, 7, 2019-09, and 2020-12, along
    # with OpenAPI 3.0 and 3.1.
    #
    # Schemas are validated against the meta-schema their `$schema` declares.
    # Schemas that don't declare one are validated against draft-04, like the
    # default adapter, unless another `meta_schema` is configured:
    #
    #   JsonMatchers.adapter = JsonMatchers::Adapters::JsonSchemer.new(
    #     meta_schema: "https://json-schema.org/draft/2020-12/schema",
    #   )
    #
    # References are only resolved against the schemas in the schema root:
    # nothing is read from the network, or from files outside the schema root.
    class JsonSchemer < Base
      DRAFT4 = "http://json-schema.org/draft-04/schema#".freeze

      Schema = Struct.new(:data)

      REFERENCE_ERRORS = [
        :InvalidRefResolution,
        :InvalidRefPointer,
        :UnknownRef,
      ].freeze
      private_constant :REFERENCE_ERRORS

      def self.gem_name
        "json_schemer"
      end

      def initialize(meta_schema: DRAFT4)
        super()
        @meta_schema = meta_schema
        @reference_errors =
          REFERENCE_ERRORS.map { |name| ::JSONSchemer.const_get(name) }
      end

      def parse(data)
        unless data.is_a?(Hash) || data == true || data == false
          invalid_schema!("#{data.inspect} is not a schema")
        end

        data = normalize_meta_schema(data)
        error = ::JSONSchemer.validate_schema(data, **options({})).first

        invalid_schema!(error.fetch("error")) if error

        Schema.new(data)
      rescue *reference_errors => e
        invalid_schema!("#{e.class.name.split('::').last}: #{e.message}")
      end

      def registry(documents)
        schemas_by_uri(documents).transform_values do |data|
          normalize_meta_schema(data)
        end
      end

      # `json_schemer` resolves references when they're first validated
      # against, so make sure the schemas they refer to are in the registry
      # before then.
      def build(schema, registry)
        Identifiers.each_reference(schema.data) do |reference|
          uri = Identifiers.reference_uri(reference)

          next if uri.nil? || uri == :local || registry.key?(uri)

          unresolvable_reference!("Unresolvable reference: #{reference}")
        end

        ::JSONSchemer.schema(schema.data, **options(registry))
      rescue *reference_errors => e
        unresolvable_reference!(e.message)
      end

      def validate(validator, json)
        error = validator.validate(json).first

        error ? [error.fetch("error")] : []
      rescue *reference_errors => e
        ["Unresolvable reference: #{e.message}"]
      end

      private

      attr_reader :meta_schema, :reference_errors

      def options(registry)
        {
          meta_schema: meta_schema,
          ref_resolver: ->(uri) { registry[Identifiers.normalize(uri)] },
        }
      end
    end
  end
end
