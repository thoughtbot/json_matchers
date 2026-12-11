require "pathname"
require "json_matchers/version"
require "json_matchers/matcher"
require "json_matchers/errors"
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

  def self.path_to_schema(schema_name)
    Pathname.new(schema_root).join("#{schema_name}.json")
  end

  # The parsed and expanded schemas within `schema_root`, shared across
  # assertions for the life of the process.
  def self.schema_cache
    SCHEMA_CACHE_MUTEX.synchronize do
      root = schema_root.to_s
      glob = schema_glob && Array(schema_glob).map(&:to_s)

      if @schema_cache.nil? ||
          @schema_cache.schema_root != root ||
          @schema_cache.schema_glob != glob
        @schema_cache = SchemaCache.new(root, glob)
      end

      @schema_cache
    end
  end
end
