require "json"
require "pathname"
require "json_matchers/errors"
require "json_matchers/identifiers"
require "json_matchers/parser"

module JsonMatchers
  # Parses the schemas declared within a schema root, resolves their
  # references, and holds onto the results so that they can be shared across
  # assertions.
  #
  # The schemas are parsed, and their references resolved, by an adapter (see
  # `JsonMatchers::Adapters::Base`). Rather than resolving every schema's
  # references against every other schema, each schema is resolved against
  # the schemas it references (directly or indirectly), and only when an
  # assertion depends on it.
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
    # A JSON document within the schema root, as it's passed to the adapter.
    Document = Struct.new(:path, :signature, :uri, :data, :schema) do
      def references
        return @references if defined?(@references)

        @references = SchemaCache.references_in(data)
      end

      def schemas_by_uri
        @schemas_by_uri ||= Identifiers.schemas_by_uri(data)
      end
    end

    Expansion = Struct.new(:validator, :signatures)
    private_constant :Expansion

    attr_reader :schema_root, :schema_glob, :adapter

    # Collects the normalized URIs of every `$ref` within a schema's JSON,
    # without the JSON Pointer fragment. References that resolve within the
    # same schema don't have a URI.
    #
    # Returns `nil` when a reference can't be parsed, or has a relative URI.
    def self.references_in(data)
      uris = []

      Identifiers.each_reference(data) do |reference|
        uri = Identifiers.reference_uri(reference)

        return nil if uri.nil?

        uris << uri unless uri == :local
      end

      uris
    end

    # `schema_glob` limits which files within `schema_root` are treated as
    # schemas: a pattern (or an Array of patterns) relative to `schema_root`.
    # When it's `nil`, every `*.json` file is a schema.
    #
    # `adapter` parses the schemas and validates JSON against them.
    def initialize(schema_root, schema_glob = nil, adapter = nil)
      @schema_root = schema_root.to_s
      @schema_glob = schema_glob && Array(schema_glob).map(&:to_s).freeze
      @adapter = adapter || JsonMatchers.adapter
      @root = File.expand_path(@schema_root)
      @mutex = Mutex.new
      @listing = nil
      @listed = false
      reset
    end

    # Returns the adapter's validator for the schema declared at
    # `schema_path`, with its references resolved.
    #
    # Raises `JsonMatchers::InvalidSchemaError` when the schema at
    # `schema_path` cannot be parsed, and
    # `JsonMatchers::UnresolvableReferenceError` when its references cannot be
    # resolved.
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
          rescue UnresolvableReferenceError
            # A schema it depends on might have been added (or have changed)
            # since the schema root was last listed.
            raise if @listed || !rescan

            expand(path)
          end

        # Listing the schema root may have started over.
        @expansions[path] = expansion

        expansion.validator
      end
    end

    private

    attr_reader :mutex, :root, :documents, :expansions

    def reset
      @documents = {}
      @registry = nil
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

    # Builds a validator for the schema at `path`, and records the signatures
    # of the files its references were resolved against.
    def expand(path, retry_stale: true)
      parser = Parser.new(Pathname.new(path))
      schema = parser.parse(adapter)
      dependencies = dependencies_of(parser.data)
      signatures = signatures_for(path, dependencies)

      # The documents were parsed when they were first needed, which might
      # have been before they were last modified. Only start over once: should
      # they change again, the next fetch will notice.
      if retry_stale && changed?(signatures)
        reset

        return expand(path, retry_stale: false)
      end

      validator = adapter.build(schema, registry_for(dependencies))

      Expansion.new(validator, signatures)
    end

    # The signatures of the schema at `path` and the files its dependencies
    # were parsed from. Without dependencies, its references were resolved
    # against every schema in the schema root.
    def signatures_for(path, dependencies)
      signatures = { path => signature(path) }

      if dependencies
        dependencies.each do |document|
          signatures[document.path] = document.signature
        end
      else
        signatures.update(registry_signatures)
      end

      signatures
    end

    def registry_for(dependencies)
      if dependencies
        adapter.registry(dependencies)
      else
        registry
      end
    end

    # The documents referenced by a schema's JSON, directly or indirectly.
    #
    # Returns `nil` when a reference can't be traced to the `id` of a document
    # in the schema root (for example, a relative reference, or a reference to
    # an `id` declared within a nested schema). Those references are resolved
    # against every document instead.
    def dependencies_of(data)
      pending = SchemaCache.references_in(data)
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

      document = read_document(path)

      document if document && document.uri == uri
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

    # The adapter's registry of every schema in the schema root. This
    # mirrors resolving references before they could be traced to the
    # documents they depend on.
    def registry
      @registry ||= begin
        documents = each_schema.to_a
        @registry_signatures =
          documents.map { |document| [document.path, document.signature] }.to_h

        adapter.registry(documents)
      end
    end

    def registry_signatures
      registry
      @registry_signatures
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

        document = read_document(path)

        yield document if document
      end
    end

    # Reads and parses the document at `path`, or returns `nil` when it can't
    # be read, or isn't a valid schema.
    def read_document(path)
      signature = signature(path)
      parser = Parser.new(Pathname.new(path))
      schema = parser.parse(adapter)

      if signature
        Document.new(path, signature, Identifiers.declared_uri(parser.data),
                     parser.data, schema)
      end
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

    # Reads the JSON document at `path`, and returns the normalized URI of
    # its `$id` (or `id`), along with whether it declares one at any depth.
    def declared_ids(path)
      data = JSON.parse(File.read(path))

      [Identifiers.declared_uri(data), Identifiers.declares_id?(data)]
    rescue JSON::ParserError, SystemCallError
      [nil, false]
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
