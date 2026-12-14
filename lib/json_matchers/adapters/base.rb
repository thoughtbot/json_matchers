require "json_matchers/errors"
require "json_matchers/identifiers"

module JsonMatchers
  module Adapters
    # The interface between JsonMatchers and a JSON Schema implementation.
    #
    # JsonMatchers finds the schemas in `JsonMatchers.schema_root`, works out
    # which of them a schema refers to, and notices when they change. An
    # adapter parses those schemas, resolves references against them, and
    # validates JSON:
    #
    # 1. `parse(data)` is called with every JSON document that's read from the
    #    schema root, and returns the adapter's representation of the schema.
    # 2. `registry(documents)` is called with the documents a schema may refer
    #    to, and returns whatever the adapter resolves references against. The
    #    result can be reused by several calls to `build`.
    # 3. `build(schema, registry)` returns a validator for a schema returned by
    #    `parse`. The validator is reused until the schema (or a schema it
    #    refers to) changes.
    # 4. `validate(validator, json)` returns the messages describing why the
    #    JSON is invalid, or an empty Array when it's valid.
    #
    # Each document passed to `registry` responds to:
    #
    # * `uri`, the normalized URI of the `$id` (or `id`) the document declares
    #   (or `nil`)
    # * `data`, the document's parsed JSON
    # * `schema`, the value `parse` returned for it
    # * `schemas_by_uri`, the (sub)schemas within the document that declare an
    #   `$id` (or `id`), keyed by their normalized URI
    #
    # Subclasses must not depend on global state that's shared with other
    # validations unless they guard it.
    class Base
      # The gem that the adapter depends on.
      def self.gem_name
        raise NotImplementedError
      end

      def self.require_gem(feature = gem_name)
        require feature
      rescue LoadError => e
        message = "The #{gem_name} JsonMatchers adapter requires the " \
          "#{gem_name} gem. Add `gem \"#{gem_name}\"` to your Gemfile. " \
          "(#{e.message})"

        raise LoadError, message
      end

      # Requires the gem that the adapter depends on, so that a missing gem is
      # reported when the adapter is configured.
      def initialize
        self.class.require_gem
      end

      def name
        self.class.gem_name
      end

      def parse(_data)
        raise NotImplementedError
      end

      def registry(_documents)
        raise NotImplementedError
      end

      def build(_schema, _registry)
        raise NotImplementedError
      end

      def validate(_validator, _json)
        raise NotImplementedError
      end

      private

      def invalid_schema!(message)
        raise InvalidSchemaError, message
      end

      def unresolvable_reference!(message)
        raise UnresolvableReferenceError, message
      end

      # The JSON documents (and the subschemas within them) that declare an
      # `$id` (or `id`), keyed by its normalized URI.
      def schemas_by_uri(documents)
        documents.each_with_object({}) do |document, schemas|
          document.schemas_by_uri.each do |uri, schema|
            schemas[uri] ||= schema
          end
        end
      end

      # The meta-schemas of drafts 1 through 7 are identified by `http://`
      # URIs, but they're often declared with `https://`. Implementations that
      # look up the meta-schema by its URI only recognize the `http://` form.
      # (The meta-schemas of later drafts are identified by `https://` URIs.)
      def normalize_meta_schema(data)
        return data unless data.is_a?(Hash) && data["$schema"].is_a?(String)

        meta_schema = data["$schema"].
          sub(%r{\Ahttps://json-schema\.org/(?=draft-0\d/)}, "http://json-schema.org/")

        return data if meta_schema == data["$schema"]

        data.merge("$schema" => meta_schema)
      end
    end
  end
end
