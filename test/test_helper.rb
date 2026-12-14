require "minitest/autorun"
require "json_matchers/minitest/assertions"

JsonMatchers.adapter = ENV.fetch("JSON_MATCHERS_ADAPTER", "json_schema")

JsonMatchers.schema_root = "/test/support/api/schemas"

Minitest::Test.include(JsonMatchers::Minitest::Assertions)

Dir["./test/support/**/*.rb"].sort.each { |file| require file }
