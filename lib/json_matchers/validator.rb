module JsonMatchers
  class Validator
    def initialize(schema_cache:, schema_path:)
      @schema_cache = schema_cache
      @schema_path = schema_path
    end

    def validate(payload)
      validator = schema_cache.fetch(schema_path)

      schema_cache.adapter.validate(validator, payload.as_json)
    rescue UnresolvableReferenceError => e
      [e.message]
    end

    private

    attr_reader :schema_cache, :schema_path
  end
end
