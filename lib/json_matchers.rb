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
  end

  def self.path_to_schema(schema_name)
    Pathname.new(schema_root).join("#{schema_name}.json")
  end

  # The parsed and expanded schemas within `schema_root`, shared across
  # assertions for the life of the process.
  def self.schema_cache
    SCHEMA_CACHE_MUTEX.synchronize do
      if @schema_cache.nil? || @schema_cache.schema_root != schema_root.to_s
        @schema_cache = SchemaCache.new(schema_root)
      end

      @schema_cache
    end
  end
end
