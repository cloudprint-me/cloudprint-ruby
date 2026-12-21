# frozen_string_literal: true

require_relative "lib/cloudprint_sdk/version"

Gem::Specification.new do |spec|
  spec.name = "cloudprint_sdk"
  spec.version = CloudPrintSDK::VERSION
  spec.authors = ["CloudPrint"]
  spec.summary = "Ruby client for the CloudPrint public API"
  spec.description = "Print PDFs and RAW labels, manage customer installations and provision managed accounts."
  spec.license = "MIT"
  spec.homepage = "https://cloudprint.me"
  spec.metadata = {
    "source_code_uri" => "https://github.com/cloudprint-me/cloudprint-ruby",
    "bug_tracker_uri" => "https://github.com/cloudprint-me/cloudprint-ruby/issues",
    "changelog_uri" => "https://github.com/cloudprint-me/cloudprint-ruby/blob/main/CHANGELOG.md",
    "documentation_uri" => "https://cloudprint.me/docs/"
  }
  spec.required_ruby_version = ">= 3.3"
  spec.files = Dir["lib/**/*.rb", "docs/*.md", "examples/*.rb", "README.md", "LICENSE"].sort
end
