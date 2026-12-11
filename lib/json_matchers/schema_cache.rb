require "json_schema"
require "json_matchers/parser"

module JsonMatchers
  # Parses the schemas declared within a schema root, expands their
  # references, and holds onto the results so that they can be shared across
  # assertions.
  #
  # Expanding a schema's references visits every schema in the document store
  # it's expanded against. Rather than expanding every schema against every
  # other schema, each schema is expanded against the schemas it references
  # (directly or indirectly), and only when an assertion depends on it.
  #
  # The work is only repeated when a schema file is added, removed, or
  # modified.
  class SchemaCache
    Document = Struct.new(:schema, :references, :expanded)
    private_constant :Document

    attr_reader :schema_root

    def initialize(schema_root)
      @schema_root = schema_root.to_s
      @mutex = Mutex.new
      @fingerprint = nil
      reset
    end

    # Returns the schema declared at `schema_path`, with its references
    # expanded.
    #
    # Raises `JsonMatchers::InvalidSchemaError` when the schema at
    # `schema_path` cannot be parsed, and `JsonSchema::Error` when its
    # references cannot be expanded.
    def fetch(schema_path)
      key = schema_path.to_s

      mutex.synchronize do
        refresh

        expanded_schemas.fetch(key) do
          expanded_schemas[key] = expand(Parser.new(schema_path).parse)
        end
      end
    end

    private

    attr_reader :mutex, :expanded_schemas

    def reset
      @documents = nil
      @document_store = nil
      @expanded_schemas = {}
    end

    def refresh
      fingerprint = schema_paths.map do |path|
        stat = File.stat(path) rescue nil
        stat && [path, stat.size, stat.mtime]
      end

      if fingerprint != @fingerprint
        @fingerprint = fingerprint
        reset
      end
    end

    def expand(schema)
      dependencies = dependencies_of(schema)

      store =
        if dependencies
          dependencies.each { |document| expand_document(document, dependencies) }

          build_store(dependencies.map(&:schema))
        else
          # Expansion registers the schema (and its sub-schemas) with the store
          # it is given, so expand against a copy of the shared store.
          build_store(document_store.map { |_uri, stored_schema| stored_schema })
        end

      schema.expand_references!(store: store)

      schema
    end

    # Expands a schema shared by the documents in the schema root against its
    # dependencies, which must include all of its own dependencies.
    #
    # Schemas that fail to expand are left as-is. Should the asserted schema
    # depend on one of them, its own expansion will fail with a message
    # describing the unresolved reference.
    def expand_document(document, dependencies)
      return if document.expanded

      document.schema.expand_references(store: build_store(dependencies.map(&:schema)))
      document.expanded = true
    end

    # The documents referenced by `schema`, directly or indirectly.
    #
    # Returns `nil` when a reference can't be traced to the `id` of a document
    # in the schema root (for example, a relative reference, or a reference to
    # an `id` declared within a nested schema). Those references are resolved
    # against a store containing every document instead.
    def dependencies_of(schema)
      pending = references_in(schema.data)
      dependencies = {}

      return nil if pending.nil?

      until pending.empty?
        uri = pending.shift

        next if dependencies.key?(uri)

        document = documents[uri]

        return nil if document.nil? || document.references.nil?

        dependencies[uri] = document
        pending.concat(document.references)
      end

      dependencies.values
    end

    # Collects the URIs of every `$ref` within a schema's JSON, without the
    # JSON Pointer fragment. References that resolve within the same schema
    # don't have a URI.
    #
    # Returns `nil` when a reference has a relative URI.
    def references_in(data, uris = [])
      case data
      when Hash
        data.each do |key, value|
          if key == "$ref" && value.is_a?(String)
            uri = parse_reference_uri(value) or return nil

            if uri == :local
              next
            elsif uri.absolute? || uri.host || uri.path.start_with?("/")
              uris << uri.to_s
            else
              return nil
            end
          elsif references_in(value, uris).nil?
            return nil
          end
        end
      when Array
        data.each { |value| return nil if references_in(value, uris).nil? }
      end

      uris
    end

    # Returns the URI portion of a `$ref`, `:local` when the reference
    # resolves within the same schema, or `nil` when it can't be parsed.
    def parse_reference_uri(reference)
      JsonReference.reference(reference).uri || :local
    rescue URI::Error
      nil
    end

    # Documents in the schema root, keyed by the URI of their `id`. Schemas
    # are parsed once and shared, and their references are expanded once one
    # of them is asserted against.
    def documents
      @documents ||= each_schema.each_with_object({}) do |schema, documents|
        documents[schema.uri.chomp("#")] =
          Document.new(schema, references_in(schema.data), false)
      end
    end

    # A store containing every schema in the schema root, each expanded
    # against all of the others. This mirrors the store used before
    # references could be traced to the documents they depend on.
    def document_store
      @document_store ||= begin
        schemas = each_schema.to_a
        store = build_store(schemas)

        schemas.each { |schema| schema.expand_references(store: store) }

        store
      end
    end

    def build_store(schemas)
      schemas.each_with_object(JsonSchema::DocumentStore.new) do |schema, store|
        store.add_schema(schema)
      end
    end

    # A schema root can contain JSON documents that aren't schemas (or aren't
    # valid). They shouldn't prevent unrelated schemas from being asserted
    # against, so they're skipped. An invalid schema still raises when it's
    # the one being asserted against.
    def each_schema
      return to_enum(:each_schema) unless block_given?

      @fingerprint.compact.each do |path, *|
        begin
          schema = Parser.new(Pathname.new(path)).parse
        rescue InvalidSchemaError
          next
        end

        yield schema unless schema.uri.nil?
      end
    end

    def schema_paths
      # follow one symlink and direct children
      # http://stackoverflow.com/questions/357754/can-i-traverse-symlinked-directories-in-ruby-with-a-glob
      #
      # The pattern matches nested files more than once, so remove duplicates.
      Dir.glob("#{schema_root}/**{,/*/**}/*.json").uniq.sort
    end
  end
end
