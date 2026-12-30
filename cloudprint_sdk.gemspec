# frozen_string_literal: true

require_relative "lib/cloudprint_sdk/version"

Gem::Specification.new do |spec|
  spec.name = "cloudprint_sdk"
  spec.version = CloudPrintSDK::VERSION
  spec.authors = ["CloudPrint"]
  spec.summary = "Official CloudPrint SDK for Ruby"
  spec.description = "Official CloudPrint Ruby SDK for remote printing. Print PDFs, ZPL labels and receipts on local printers from your Ruby application."
  spec.license = "MIT"
  spec.homepage = "https://cloudprint.me/"
  spec.metadata = {
    "source_code_uri" => "https://github.com/cloudprint-me/cloudprint-ruby",
    "bug_tracker_uri" => "https://github.com/cloudprint-me/cloudprint-ruby/issues",
    "changelog_uri" => "https://github.com/cloudprint-me/cloudprint-ruby/blob/main/CHANGELOG.md",
    "documentation_uri" => "https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/api.md"
  }
  spec.required_ruby_version = ">= 3.3"
  spec.files = Dir["lib/**/*.rb", "docs/*.md", "examples/*.rb", "README.md", "CHANGELOG.md", "LICENSE"].sort
end
