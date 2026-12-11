require "json_schema"
require "json_matchers/parser"

module JsonMatchers
  # Parses the schemas declared within a schema root, expands their
  # references, and holds onto the results so that they can be shared across
  # assertions.
  #
  # Parsing and expanding every schema is expensive (each expansion visits every
  # schema in the document store), so the work is done once and only repeated
  # when a schema file is added, removed, or modified.
  class SchemaCache
    attr_reader :schema_root

    def initialize(schema_root)
      @schema_root = schema_root.to_s
      @mutex = Mutex.new
      @fingerprint = nil
      reset
    end

    # Returns the schema declared at `schema_path`, with its references
    # expanded against every other schema within the schema root.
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

    # Expand references against a copy of the shared store, since expansion
    # registers the schema (and its sub-schemas) with the store it is given.
    def expand(schema)
      store = JsonSchema::DocumentStore.new
      document_store.each { |_uri, stored_schema| store.add_schema(stored_schema) }

      schema.expand_references!(store: store)

      schema
    end

    def document_store
      @document_store ||= build_document_store
    end

    def build_document_store
      document_store = JsonSchema::DocumentStore.new

      schemas = @fingerprint.compact.map { |path, *| parse_quietly(path) }.compact
      schemas.each { |schema| document_store.add_schema(schema) }

      # Schemas that fail to expand are left in the store as-is. Should the
      # asserted schema depend on one of them, its own expansion will fail
      # with a message describing the unresolved reference.
      schemas.each { |schema| schema.expand_references(store: document_store) }

      document_store
    end

    # A schema root can contain JSON documents that aren't schemas (or aren't
    # valid). They shouldn't prevent unrelated schemas from being asserted
    # against, so they're excluded from the store. An invalid schema still
    # raises when it's the one being asserted against.
    def parse_quietly(path)
      Parser.new(Pathname.new(path)).parse
    rescue InvalidSchemaError
      nil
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
