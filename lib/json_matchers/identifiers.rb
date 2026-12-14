require "uri"

module JsonMatchers
  # Finds the `id` (or `$id`) a schema declares, and the URIs that `$ref`
  # values refer to, without depending on a particular JSON Schema
  # implementation.
  #
  # URIs are normalized so that the URI a schema declares and the URI a
  # reference refers to can be compared as Strings: the fragment and any
  # trailing slash are removed, and `file:///path` becomes `file:/path`.
  module Identifiers
    ID_KEYS = ["$id", "id"].freeze

    module_function

    # Returns the normalized URI that the root of the JSON document declares
    # with its `$id` (or `id`), or `nil` when it doesn't declare one (or it
    # isn't absolute).
    def declared_uri(data)
      return nil unless data.is_a?(Hash)

      id = ID_KEYS.map { |key| data[key] }.detect { |id| id.is_a?(String) }

      absolute_uri(id) if id
    end

    # Whether the JSON document declares an `$id` (or `id`) at any depth.
    def declares_id?(data)
      case data
      when Hash
        ID_KEYS.any? { |key| data[key].is_a?(String) } ||
          data.each_value.any? { |value| declares_id?(value) }
      when Array
        data.any? { |value| declares_id?(value) }
      else
        false
      end
    end

    # The (sub)schemas within the JSON document that declare an absolute
    # `$id` (or `id`), keyed by their normalized URI.
    def schemas_by_uri(data, schemas = {})
      case data
      when Hash
        uri = declared_uri(data)
        schemas[uri] ||= data if uri

        data.each_value { |value| schemas_by_uri(value, schemas) }
      when Array
        data.each { |value| schemas_by_uri(value, schemas) }
      end

      schemas
    end

    # Yields the value of every `$ref` within the JSON document.
    def each_reference(data, &block)
      case data
      when Hash
        data.each do |key, value|
          if key == "$ref" && value.is_a?(String)
            yield value
          else
            each_reference(value, &block)
          end
        end
      when Array
        data.each { |value| each_reference(value, &block) }
      end
    end

    # Returns the normalized URI portion of a `$ref`, `:local` when the
    # reference resolves within the same schema, or `nil` when it can't be
    # parsed or is relative.
    def reference_uri(reference)
      uri = reference.split("#", 2).first

      if uri.nil? || uri.empty?
        :local
      else
        absolute_uri(uri)
      end
    end

    # Normalizes a URI that's absolute (or has an absolute path), and returns
    # `nil` for any other URI.
    def absolute_uri(value)
      uri = URI.parse(value.to_s)

      normalize(uri) if uri.absolute? || uri.path.to_s.start_with?("/")
    rescue URI::Error
      nil
    end

    def normalize(uri)
      uri = URI.parse(uri.to_s) unless uri.is_a?(URI::Generic)
      uri = uri.dup
      uri.fragment = nil

      if uri.scheme == "file" && uri.host.to_s.empty?
        "file:#{uri.path}"
      else
        uri.to_s.chomp("/")
      end
    rescue URI::Error
      nil
    end
  end
end
