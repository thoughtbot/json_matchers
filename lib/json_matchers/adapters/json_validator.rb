require "json_matchers/adapters/base"

module JsonMatchers
  module Adapters
    # Validates with the `json-schema` gem (https://github.com/voxpupuli/json-schema),
    # which implements JSON Schema drafts 1 through 4, and some of draft-06.
    #
    # References are only resolved against the schemas in the schema root:
    # nothing is read from the network, or from files outside the schema root.
    #
    # `json-schema` caches every schema it reads in a single, process-wide
    # cache, and looks references up in it while validating. So that schemas
    # from one validation can't leak into another (or become stale when the
    # files they were read from change), each validator remembers the schemas
    # it read when it was built, and only those are cached while it
    # validates. The cache is restored afterwards. Validations with this
    # adapter are serialized.
    class JsonValidator < Base
      # The parsed schema, and the meta-schema it's validated against.
      Schema = Struct.new(:data, :version)

      # The `JSON::Validator`, along with the schemas it read while it was
      # built (keyed as `json-schema` caches them).
      Validator = Struct.new(:validator, :schemas)

      LOCK = Mutex.new
      private_constant :LOCK

      def self.gem_name
        "json-schema"
      end

      # `version` is the draft to validate schemas that don't declare a
      # `$schema` against (like `"draft4"`). By default, it's the latest draft
      # that `json-schema` supports.
      def initialize(version: nil)
        super()
        @version = version
      end

      def parse(data)
        invalid_schema!("#{data.inspect} isn't a schema") if !data.is_a?(Hash)

        data = normalize_meta_schema(data)
        version = version_for(data)
        errors = isolated do
          ::JSON::Validator.fully_validate(version.metaschema, data)
        end

        invalid_schema!(errors.join("\n")) if errors.any?

        Schema.new(data, version)
      rescue ::JSON::Schema::SchemaError => e
        invalid_schema!(e.message)
      end

      def registry(documents)
        schemas_by_uri(documents).transform_values do |data|
          normalize_meta_schema(data)
        end
      end

      # Reads every schema the schema refers to (directly or indirectly), so
      # an unresolvable reference is reported before validating.
      def build(schema, registry)
        isolated do
          validator = new_validator(schema, registry)

          Validator.new(validator, ::JSON::Validator.schemas.dup)
        end
      end

      def validate(validator, json)
        isolated(validator.schemas) do
          validator.validator.validate(json)
        end
      end

      private

      attr_reader :version

      def new_validator(schema, registry)
        ::JSON::Validator.new(
          schema.data,
          schema_reader: Reader.new(registry),
          version: version,
          record_errors: true,
          parse_data: false,
        )
      rescue ::JSON::Schema::ReadError,
             ::JSON::Schema::SchemaError,
             ::JSON::Schema::SchemaParseError => e
        unresolvable_reference!(e.message)
      end

      def version_for(data)
        if data["$schema"].is_a?(String)
          ::JSON::Validator.validator_for_uri(data["$schema"])
        else
          ::JSON::Validator.validator_for_name(version)
        end
      end

      # Replaces the schemas `json-schema` has cached with `schemas` while
      # yielding.
      def isolated(schemas = {})
        LOCK.synchronize do
          cached = ::JSON::Validator.schemas.dup
          replace_cache(schemas)

          begin
            yield
          ensure
            replace_cache(cached)
          end
        end
      end

      def replace_cache(schemas)
        ::JSON::Validator.clear_cache
        schemas.each_value { |schema| ::JSON::Validator.add_schema(schema) }
      end

      # Reads the schemas that references refer to from the schema root. The
      # meta-schemas bundled with `json-schema` are read from the gem.
      class Reader
        def initialize(registry)
          @registry = registry
          @bundled = ::JSON::Schema::Reader.new(
            accept_uri: false,
            accept_file: ->(path) { path.to_s.start_with?(Reader.resources) },
          )
        end

        def read(location)
          data = registry[Identifiers.normalize(location.to_s)]

          if data
            ::JSON::Schema.new(data, ::JSON::Util::URI.parse(location.to_s))
          else
            bundled.read(location)
          end
        end

        # The directory containing the meta-schemas bundled with the gem.
        def self.resources
          @resources ||= File.expand_path(
            "../../../resources",
            ::JSON::Validator.instance_method(:validate).source_location.first,
          )
        end

        private

        attr_reader :registry, :bundled
      end
      private_constant :Reader
    end
  end
end
