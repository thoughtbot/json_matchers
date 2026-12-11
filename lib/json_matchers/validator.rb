module JsonMatchers
  class Validator
    def initialize(schema_cache:, schema_path:)
      @schema_cache = schema_cache
      @schema_path = schema_path
    end

    def validate(payload)
      json_schema.validate!(payload.as_json, fail_fast: true)

      []
    rescue JsonSchema::Error => error
      [error.message]
    end

    private

    attr_reader :schema_cache, :schema_path

    def json_schema
      schema_cache.fetch(schema_path)
    end
  end
end
