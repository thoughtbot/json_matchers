require "json_matchers/adapters/base"

module JsonMatchers
  module Adapters
    # Validates with the `json_schema` gem (https://github.com/brandur/json_schema),
    # which implements JSON Schema draft-04 (and hyper-schema). This is the
    # default adapter.
    #
    # Schemas refer to one another by the `id` they declare, like
    # `file:/users/index.json#`.
    class JsonSchema < Base
      # The parsed schema, and whether its references have been expanded.
      # Schemas shared by several assertions are only expanded once.
      Schema = Struct.new(:schema, :expanded)

      def self.gem_name
        "json_schema"
      end

      def parse(data)
        Schema.new(::JsonSchema.parse!(data), false)
      rescue ::JsonSchema::Error => e
        invalid_schema!(e.message)
      end

      # A document store containing the documents, each with its references
      # expanded against the others. Expanding a schema registers the schemas
      # nested within it that declare an `id`, so they can be referred to too.
      #
      # Schemas that fail to expand are left as-is. Should the asserted schema
      # depend on one of them, its own expansion fails with a message
      # describing the unresolved reference.
      def registry(documents)
        schemas = documents.map(&:schema).select { |schema| schema.schema.uri }
        store = build_store(schemas.map(&:schema))

        schemas.each do |schema|
          next if schema.expanded

          schema.schema.expand_references(store: store)
          schema.expanded = true
        end

        store
      end

      # Expansion registers the schema (and its subschemas) with the store
      # it's given, so expand against a copy of the registry.
      def build(schema, registry)
        schema = schema.schema
        store = build_store(registry.map { |_uri, stored| stored })

        schema.expand_references!(store: store)

        schema
      rescue ::JsonSchema::Error => e
        unresolvable_reference!(e.message)
      end

      def validate(schema, json)
        schema.validate!(json, fail_fast: true)

        []
      rescue ::JsonSchema::Error => e
        [e.message]
      end

      private

      def build_store(schemas)
        schemas.each_with_object(::JsonSchema::DocumentStore.new) do |s, store|
          store.add_schema(s)
        end
      end
    end
  end
end
