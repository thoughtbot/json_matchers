source "https://rubygems.org"

ruby file: ".ruby-version"

# Specify your gem's dependencies in json_matchers.gemspec
gemspec

gem "activesupport"
gem "factory_bot", ">= 4.8"
# The gems the other adapters depend on. Run the suite with one of them with
# `JSON_MATCHERS_ADAPTER=json-schema bundle exec rake`.
gem "json-schema"
gem "json_schemer"
gem "minitest"
gem "minitest-mock"
gem "rake"
gem "rspec", "~> 3.0"
# Keep the RuboCop version in sync with .hound.yml.
gem "rubocop", "1.81.7", require: false
gem "rubocop-performance", "1.26.1", require: false
