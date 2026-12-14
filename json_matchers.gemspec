# coding: utf-8

lib = File.expand_path("lib", __dir__)
$LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)
require "json_matchers/version"

Gem::Specification.new do |spec|
  spec.name          = "json_matchers"
  spec.version       = JsonMatchers::VERSION
  spec.authors       = ["Sean Doyle"]
  spec.email         = ["sean.p.doyle24@gmail.com"]
  spec.summary       = "Validate your Rails JSON API's JSON"
  spec.description   = "Validate your Rails JSON API's JSON"
  spec.homepage      = "https://github.com/thoughtbot/json_matchers"
  spec.license       = "MIT"

  spec.required_ruby_version = ">= 2.5"

  spec.files         = `git ls-files -z`.split("\x0")
  spec.executables   = spec.files.grep(%r{^bin/}) { |f| File.basename(f) }
  spec.test_files    = spec.files.grep(%r{^(test|spec|features)/})
  spec.require_paths = ["lib"]

  spec.add_dependency("json_schema")
end
