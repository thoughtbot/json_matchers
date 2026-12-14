require "json"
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
  # Schemas are read when they're first needed. A reference like
  # `file:/users/index.json#` most likely refers to the schema at
  # `users/index.json` within the schema root, so that file is read first.
  # The rest of the schema root is only listed (and its JSON documents read)
  # when a reference can't be found that way, for example when a schema
  # declares an `id` that doesn't match its path.
  #
  # The work is only repeated when a schema changes. Before every assertion,
  # the cache compares the size and modification time of the asserted schema,
  # along with the schemas it was expanded against. A schema that's added to
  # the schema root can only change the outcome of an assertion that
  # references it, and a reference that can't be resolved causes the cache to
  # list the schema root again.
  class SchemaCache
    Document = Struct.new(:path, :signature, :schema, :references, :expanded)
    private_constant :Document

    Expansion = Struct.new(:schema, :signatures)
    private_constant :Expansion

    attr_reader :schema_root, :schema_glob

    # `schema_glob` limits which files within `schema_root` are treated as
    # schemas: a pattern (or an Array of patterns) relative to `schema_root`.
    # When it's `nil`, every `*.json` file is a schema.
    def initialize(schema_root, schema_glob = nil)
      @schema_root = schema_root.to_s
      @schema_glob = schema_glob && Array(schema_glob).map(&:to_s).freeze
      @root = File.expand_path(@schema_root)
      @mutex = Mutex.new
      @listing = nil
      @listed = false
      reset
    end

    # Returns the schema declared at `schema_path`, with its references
    # expanded.
    #
    # Raises `JsonMatchers::InvalidSchemaError` when the schema at
    # `schema_path` cannot be parsed, and `JsonSchema::Error` when its
    # references cannot be expanded.
    def fetch(schema_path)
      path = File.expand_path(schema_path.to_s)

      mutex.synchronize do
        @listed = false
        expansion = expansions[path]

        if expansion && changed?(expansion.signatures)
          reset
          expansion = nil
        end

        expansion ||=
          begin
            expand(path)
          rescue JsonSchema::Error
            # A schema it depends on might have been added (or have changed)
            # since the schema root was last listed.
            raise if @listed || !rescan

            expand(path)
          end

        # Listing the schema root may have started over.
        @expansions[path] = expansion

        expansion.schema
      end
    end

    private

    attr_reader :mutex, :root, :documents, :expansions

    def reset
      @documents = {}
      @document_store = nil
      @expansions = {}
    end

    def signature(path)
      stat = File.stat(path)

      [stat.ino, stat.size, stat.mtime]
    rescue SystemCallError
      nil
    end

    def changed?(signatures)
      signatures.any? { |path, signature| signature(path) != signature }
    end

    # Expands the schema at `path`, and records the signatures of the files
    # it was expanded against.
    def expand(path, retry_stale: true)
      schema = Parser.new(Pathname.new(path)).parse
      dependencies = dependencies_of(schema)
      signatures = signatures_for(path, dependencies)

      # The documents were parsed when they were first needed, which might
      # have been before they were last modified. Only start over once: should
      # they change again, the next fetch will notice.
      if retry_stale && changed?(signatures)
        reset

        return expand(path, retry_stale: false)
      end

      schema.expand_references!(store: store_for(dependencies))

      Expansion.new(schema, signatures)
    end

    # The signatures of the schema at `path` and the files its dependencies
    # were parsed from. Without dependencies, it was expanded against the
    # store containing every schema in the schema root.
    def signatures_for(path, dependencies)
      signatures = { path => signature(path) }

      if dependencies
        dependencies.each do |document|
          signatures[document.path] = document.signature
        end
      else
        signatures.update(document_store_signatures)
      end

      signatures
    end

    def store_for(dependencies)
      if dependencies
        dependencies.each do |document|
          expand_document(document, dependencies)
        end

        build_store(dependencies.map(&:schema))
      else
        # Expansion registers the schema (and its sub-schemas) with the store
        # it is given, so expand against a copy of the shared store.
        build_store(document_store.map { |_uri, stored_schema| stored_schema })
      end
    end

    # Expands a schema shared by the documents in the schema root against its
    # dependencies, which must include all of its own dependencies.
    #
    # Schemas that fail to expand are left as-is. Should the asserted schema
    # depend on one of them, its own expansion will fail with a message
    # describing the unresolved reference.
    def expand_document(document, dependencies)
      return if document.expanded

      store = build_store(dependencies.map(&:schema))

      document.schema.expand_references(store: store)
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

        document = document_for(uri)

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
    # Returns `nil` when a reference can't be parsed, or has a relative URI.
    def references_in(data)
      uris = []

      each_reference(data) do |reference|
        uri = reference_uri(reference)

        return nil if uri.nil?

        uris << uri unless uri == :local
      end

      uris
    end

    # Yields the value of every `$ref` within a schema's JSON.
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

    # Returns the URI portion of a `$ref`, `:local` when the reference
    # resolves within the same schema, or `nil` when it can't be parsed or is
    # relative.
    def reference_uri(reference)
      uri = JsonReference.reference(reference).uri

      if uri.nil?
        :local
      elsif uri.absolute? || uri.host || uri.path.start_with?("/")
        uri.to_s
      end
    rescue URI::Error
      nil
    end

    # The document in the schema root whose `id` is `uri`, or `nil` when there
    # isn't one. The file whose path matches the URI is tried first. Should
    # its `id` differ, the file that declared the `id` when the schema root
    # was last listed is tried, and then the schema root is listed again.
    def document_for(uri)
      documents.fetch(uri) do
        document =
          load_document(path_for(uri), uri) || load_document(index[uri], uri)

        if document.nil? && !@listed
          rescan
          document = load_document(index[uri], uri)
        end

        # Listing the schema root may have started over.
        @documents[uri] = document
      end
    end

    def load_document(path, uri)
      return nil if path.nil?

      signature = signature(path)
      schema = parse(path)

      if signature && schema && schema.uri.chomp("#") == uri
        Document.new(path, signature, schema, references_in(schema.data), false)
      end
    end

    # The path within the schema root that a reference's URI corresponds to,
    # if any: `file:/users/index.json` corresponds to `users/index.json`.
    def path_for(uri)
      uri = URI.parse(uri)

      if local_json_file?(uri)
        path = File.expand_path(File.join(root, uri.path))

        path if path.start_with?(File.join(root, "")) && schema_file?(path)
      end
    rescue URI::Error
      nil
    end

    def local_json_file?(uri)
      [nil, "file"].include?(uri.scheme) &&
        uri.host.to_s.empty? &&
        uri.path.end_with?(".json")
    end

    # The paths of the documents in the schema root, keyed by the URI of their
    # `id`. Since a document is parsed (and its `id` compared) again when it's
    # needed, this is only used to find out which file declares an `id`.
    def index
      rescan if @listing.nil?

      @index ||= @listing.each_with_object({}) do |(path, (_, uri, _)), index|
        index[uri] = path if uri
      end
    end

    # A store containing every schema in the schema root, each expanded
    # against all of the others. This mirrors the store used before
    # references could be traced to the documents they depend on.
    def document_store
      @document_store ||= begin
        entries = each_schema.to_a
        schemas = entries.map { |_path, _signature, schema| schema }
        store = build_store(schemas)

        schemas.each { |schema| schema.expand_references(store: store) }
        @document_store_signatures =
          entries.map { |path, signature, _schema| [path, signature] }.to_h

        store
      end
    end

    def document_store_signatures
      document_store
      @document_store_signatures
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
    #
    # A document that doesn't declare an `id` (at any depth) can't be the
    # target of a reference from another document, so it's skipped too.
    def each_schema
      return to_enum(:each_schema) unless block_given?

      listing.each do |path, (_signature, _uri, ids)|
        next unless ids

        signature = signature(path)
        schema = parse(path)

        yield path, signature, schema if signature && schema && schema.uri
      end
    end

    def parse(path)
      Parser.new(Pathname.new(path)).parse
    rescue InvalidSchemaError, SystemCallError
      nil
    end

    # The JSON documents in the schema root, listed at most once per fetch.
    def listing
      rescan unless @listed

      @listing
    end

    # Lists the JSON documents in the schema root, along with the `id` each
    # one declares. Documents that haven't changed since the last listing
    # aren't read again. Starts over when any of them were added, removed, or
    # modified.
    #
    # Returns `true` when the cache started over.
    def rescan
      previous = @listing || {}

      listing = schema_files.each_with_object({}) do |path, entries|
        signature = signature(path)
        entry = previous[path]

        entries[path] =
          if entry && entry.first == signature
            entry
          else
            [signature, *declared_ids(path)]
          end
      end

      changed = !@listing.nil? && listing != @listing
      @listing = listing
      @listed = true
      @index = nil
      reset if changed

      changed
    end

    # Reads the JSON document at `path`, and returns the URI of its `id` (as
    # `JsonSchema` would assign it to the parsed schema), along with whether
    # it declares an `id` at any depth.
    def declared_ids(path)
      data = JSON.parse(File.read(path))

      [declared_uri(data), declares_id?(data)]
    rescue JSON::ParserError, SystemCallError
      [nil, false]
    end

    def declared_uri(data)
      id = data["id"] if data.is_a?(Hash)

      return nil unless id.is_a?(String)

      uri = URI.parse(id)
      uri.fragment = nil

      uri.to_s.chomp("/") if uri.absolute? || uri.path.start_with?("/")
    rescue URI::Error
      nil
    end

    def declares_id?(data)
      case data
      when Hash
        data["id"].is_a?(String) ||
          data.each_value.any? { |value| declares_id?(value) }
      when Array
        data.any? { |value| declares_id?(value) }
      else
        false
      end
    end

    def schema_files
      if schema_glob
        Dir.glob(schema_glob, base: root).
          map { |path| File.expand_path(path, root) }.
          uniq.
          sort
      else
        # follow one symlink and direct children
        # http://stackoverflow.com/questions/357754/can-i-traverse-symlinked-directories-in-ruby-with-a-glob
        #
        # The pattern matches nested entries more than once, so remove
        # duplicates.
        Dir.glob("#{root}/**{,/*/**}/*.json").
          map { |path| File.expand_path(path) }.
          uniq.
          sort
      end
    end

    # Whether `schema_glob` matches the path, without listing the schema root.
    def schema_file?(path)
      return true if schema_glob.nil?

      relative_path = path[File.join(root, "").length..-1]

      flags = File::FNM_PATHNAME | File::FNM_EXTGLOB

      schema_glob.any? do |pattern|
        File.fnmatch?(pattern, relative_path, flags)
      end
    end
  end
end
