require "json_matchers/validator"

module JsonMatchers
  class Matcher
    def initialize(schema_path)
      @schema_path = schema_path
    end

    def matches?(payload)
      self.errors = validator.validate(payload)

      errors.empty?
    end

    def validation_failure_message
      errors.first.to_s
    end

    private

    attr_accessor :errors
    attr_reader :schema_path

    def validator
      Validator.new(schema_path: schema_path,
                    schema_cache: JsonMatchers.schema_cache)
    end
  end
end
