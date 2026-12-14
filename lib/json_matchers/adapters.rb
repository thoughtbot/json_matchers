require "json_matchers/errors"

module JsonMatchers
  # Adapters validate JSON with a particular JSON Schema implementation. Each
  # is named after the gem it adapts:
  #
  # * `json_schema` (the default) - https://github.com/brandur/json_schema
  # * `json-schema` - https://github.com/voxpupuli/json-schema
  # * `json_schemer` - https://github.com/davishmcclurg/json_schemer
  #
  # The gem an adapter depends on is only required when the adapter is first
  # used, so it only needs to be in the bundle when it's configured:
  #
  #   JsonMatchers.adapter = :json_schemer
  #
  # Any object that implements the interface documented by
  # `JsonMatchers::Adapters::Base` can be configured instead of a name.
  module Adapters
    UnknownAdapterError = Class.new(ArgumentError)

    # The adapters' names, mapped to the file that defines them and their
    # class within `JsonMatchers::Adapters`.
    REGISTRY = {
      "json_schema" => ["json_schema", :JsonSchema],
      "json-schema" => ["json_validator", :JsonValidator],
      "json_schemer" => ["json_schemer", :JsonSchemer],
    }.freeze
    private_constant :REGISTRY

    def self.names
      REGISTRY.keys
    end

    # Returns an adapter: either the one registered with `name` (a String or
    # Symbol), or `name` itself when it's already an adapter.
    def self.resolve(name)
      return name unless name.is_a?(String) || name.is_a?(Symbol)

      file, constant = REGISTRY.fetch(name.to_s) do
        message = "Unknown JsonMatchers adapter #{name.inspect}. " \
          "Use one of: #{names.join(', ')}"

        raise UnknownAdapterError, message
      end

      require "json_matchers/adapters/#{file}"

      const_get(constant).new
    end
  end
end
