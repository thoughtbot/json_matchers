require "pathname"
require "json_matchers/version"
require "json_matchers/matcher"
require "json_matchers/errors"
require "json_matchers/adapters"
require "json_matchers/schema_cache"

module JsonMatchers
  SCHEMA_CACHE_MUTEX = Mutex.new
  private_constant :SCHEMA_CACHE_MUTEX

  class << self
    attr_accessor :schema_root

    # Limits which files within `schema_root` are treated as schemas that
    # other schemas can reference: a glob pattern (or an Array of patterns),
    # relative to `schema_root`. By default, every `*.json` file is a schema.
    attr_accessor :schema_glob
  end

  DEFAULT_ADAPTER = :json_schema

  # The adapter that parses schemas and validates JSON against them (see
  # `JsonMatchers::Adapters`). Defaults to `json_schema`.
  def self.adapter
    SCHEMA_CACHE_MUTEX.synchronize do
      @adapter ||= Adapters.resolve(DEFAULT_ADAPTER)
    end
  end

  # Configures the adapter with the name of the gem it adapts (like
  # `:json_schemer` or `"json-schema"`), or with an adapter instance.
  def self.adapter=(adapter)
    adapter = Adapters.resolve(adapter || DEFAULT_ADAPTER)

    SCHEMA_CACHE_MUTEX.synchronize { @adapter = adapter }
  end

  def self.path_to_schema(schema_name)
    Pathname.new(schema_root).join("#{schema_name}.json")
  end

  # The parsed and expanded schemas within `schema_root`, shared across
  # assertions for the life of the process.
  def self.schema_cache
    current_adapter = adapter

    SCHEMA_CACHE_MUTEX.synchronize do
      root = schema_root.to_s
      glob = schema_glob && Array(schema_glob).map(&:to_s)

      if @schema_cache.nil? ||
          @schema_cache.schema_root != root ||
          @schema_cache.schema_glob != glob ||
          !@schema_cache.adapter.equal?(current_adapter)
        @schema_cache = SchemaCache.new(root, glob, current_adapter)
      end

      @schema_cache
    end
  end
end
