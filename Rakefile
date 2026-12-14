require "bundler/gem_tasks"
require "rspec/core/rake_task"
require "rake/testtask"
require "rubocop/rake_task"

RSpec::Core::RakeTask.new do |t|
  t.pattern = "spec/**/*_spec.rb"
end

Rake::TestTask.new do |t|
  t.test_files = FileList["test/**/*_test.rb"]
end

RuboCop::RakeTask.new

task(:default).clear
task default: [:spec, :test, :rubocop]
