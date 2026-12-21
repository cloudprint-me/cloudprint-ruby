# frozen_string_literal: true

require "rake/testtask"
require "standard/rake"

Rake::TestTask.new do |task|
  task.libs << "test"
  task.pattern = "test/**/*_test.rb"
end

desc "Verify the SDK against its local OpenAPI snapshot"
task :openapi do
  ruby "script/openapi.rb", "check"
end

task default: [:openapi, :standard, :test]
