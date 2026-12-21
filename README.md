<a href="https://cloudprint.me/"><img src="https://raw.githubusercontent.com/cloudprint-me/.github/main/assets/logo.svg" alt="CloudPrint" width="56" height="56"></a>

# CloudPrint Ruby SDK

[![CI](https://github.com/cloudprint-me/cloudprint-ruby/actions/workflows/ci.yml/badge.svg?branch=main&event=push)](https://github.com/cloudprint-me/cloudprint-ruby/actions/workflows/ci.yml?query=branch%3Amain) [![Ruby 3.3+](https://img.shields.io/badge/Ruby-3.3%2B-CC342D?logo=ruby&logoColor=white)](https://www.ruby-lang.org/en/downloads/branches/) [![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/LICENSE)
[![Coverage 99%](https://img.shields.io/badge/coverage-99%25-blue)](https://github.com/cloudprint-me/cloudprint-ruby/actions/workflows/ci.yml?query=branch%3Amain)

Print PDFs, labels and receipts from a Ruby application. CloudPrint Agent runs on the computer connected to the printer.

[Documentation](https://cloudprint.me/docs/) · [API reference](https://cloudprint.me/docs/api/v1/) · [Account](https://my.cloudprint.me/) · [Examples](https://github.com/cloudprint-me/cloudprint-ruby/tree/main/examples)

![Your Ruby app sends a job to the CloudPrint API. CloudPrint Agent delivers it to the printer.](https://raw.githubusercontent.com/cloudprint-me/.github/main/assets/print-flow.jpg)

## Install and try it offline

Use Ruby 3.3 or later with OpenSSL. Unpack the [source ZIP](https://github.com/cloudprint-me/cloudprint-ruby/archive/refs/heads/main.zip) or use your checkout. Run these commands from the SDK root. The [offline example](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/examples/offline.rb) simulates an account lookup without credentials, network access or a printer.

```sh
gem build cloudprint_sdk.gemspec --output cloudprint_sdk.gem
gem install --local --no-document ./cloudprint_sdk.gem
ruby examples/offline.rb
```

For a Bundler app, add `gem "cloudprint_sdk", path: "../cloudprint-ruby"` to your Gemfile, adjust the path to the unpacked SDK and run `bundle install`.

## List your printers

1. [Connect CloudPrint Agent](https://cloudprint.me/docs/getting-started/) on a computer that can already print.
2. [Create an Account API Client](https://cloudprint.me/docs/api/authentication/) with `printers:read`. Set `CLOUDPRINT_CLIENT_ID` and `CLOUDPRINT_CLIENT_SECRET` on your server. Keep credentials out of source control and logs.
3. Run `ruby examples/printing.rb printers` from the SDK root or use this read-only example in your app.

![Install CloudPrint Agent, link the computer to your account and select a printer.](https://raw.githubusercontent.com/cloudprint-me/.github/main/assets/agent-setup.jpg)

```ruby
require "cloudprint_sdk"

client = CloudPrintSDK.account(
  client_id: ENV.fetch("CLOUDPRINT_CLIENT_ID"),
  client_secret: ENV.fetch("CLOUDPRINT_CLIENT_SECRET"),
  scopes: %w[printers:read]
)

client.printers.each do |printer|
  puts [printer.printer_id, printer.name, printer.status].join("  ")
end
```

## Print a PDF

Grant `documents:write` and `print_jobs:write`. Set `CLOUDPRINT_PRINTER_ID` to the chosen printer ID. Generate and save a unique `CLOUDPRINT_IDEMPOTENCY_KEY` for this job.

**Check the printer and file first.** The [printing example](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/examples/printing.rb) submits one real job when you pass `--submit`.

```sh
ruby examples/printing.rb pdf invoice.pdf --submit
```

Save the returned ID as `PRINT_JOB_ID`. With `print_jobs:read`, run `ruby examples/printing.rb status "$PRINT_JOB_ID"`. A `printed` status means the operating system accepted the job. It cannot confirm physical output.

After a timeout, check the job before retrying. Reuse the **same key, printer, file and options** for an exact retry. Use a fresh key for a new job. On HTTP 429, respect `Retry-After`. See [errors and retries](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/printing.md#errors-and-retries).

## More examples

- [Print large PDFs, ZPL labels and documents from URLs](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/printing.md).
- [Connect existing accounts](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/platform.md#connect-an-existing-account) through the [Developer Platform](https://cloudprint.me/docs/developer-platform/).
- [Provision Managed Accounts and invite computers](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/platform.md#managed-accounts).
- [Browse the Ruby API, authentication options and pagination](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/api.md).

[Issues](https://github.com/cloudprint-me/cloudprint-ruby/issues) · [Security](https://github.com/cloudprint-me/.github/blob/main/SECURITY.md) · [MIT license](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/LICENSE)
