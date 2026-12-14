require "json"
require "json_matchers/errors"

module JsonMatchers
  # Reads a JSON document from the schema root, and parses it into a schema
  # with an adapter.
  class Parser
    def initialize(schema_path)
      @schema_path = schema_path
    end

    def data
      @data ||= JSON.parse(schema_path.read)
    rescue JSON::ParserError => e
      raise InvalidSchemaError.new(e)
    end

    def parse(adapter = JsonMatchers.adapter)
      adapter.parse(data)
    end

    private

    attr_reader :schema_path
  end
end
