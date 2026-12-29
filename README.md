[![CloudPrint](https://avatars.githubusercontent.com/u/371774525?s=56&v=4)](https://cloudprint.me/)

# CloudPrint SDK for Ruby

[![RubyGems](https://img.shields.io/gem/v/cloudprint_sdk)](https://rubygems.org/gems/cloudprint_sdk)
[![Ruby 3.3+](https://img.shields.io/badge/Ruby-3.3%2B-CC342D?logo=ruby&logoColor=white)](https://www.ruby-lang.org/en/downloads/branches/)
[![CI](https://github.com/cloudprint-me/cloudprint-ruby/actions/workflows/ci.yml/badge.svg?branch=main&event=push)](https://github.com/cloudprint-me/cloudprint-ruby/actions/workflows/ci.yml?query=branch%3Amain)
[![Coverage 99%](https://img.shields.io/badge/coverage-99%25-blue)](https://github.com/cloudprint-me/cloudprint-ruby/actions/workflows/ci.yml?query=branch%3Amain)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/LICENSE)

Print PDFs, labels and receipts from Ruby. Discover printers, track print jobs and manage customer accounts with CloudPrint.

[Documentation](https://cloudprint.me/docs/) · [Ruby API](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/api.md) · [Examples](https://github.com/cloudprint-me/cloudprint-ruby/tree/main/examples)

## Install

Use Ruby 3.3 or later with OpenSSL. The SDK has no runtime gem dependencies.

```sh
gem install cloudprint_sdk
```

For a Bundler project, run `bundle add cloudprint_sdk` and prefix Ruby commands with `bundle exec`.

To try the SDK without credentials or a printer, save the [offline example](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/examples/offline.rb) as `offline.rb` and run `ruby offline.rb`. It simulates an account lookup without network access.

## Getting started

[Connect a printer](https://cloudprint.me/docs/getting-started/) using [CloudPrint Agent](https://cloudprint.me/download-agent/). Create an [Account API Client](https://cloudprint.me/docs/api/authentication/) in your [CloudPrint account](https://my.cloudprint.me/). Set `CLOUDPRINT_CLIENT_ID` and `CLOUDPRINT_CLIENT_SECRET` on your server. Keep both out of source control and logs.

Grant only the scopes your application needs.

| Scope | Purpose |
| --- | --- |
| `printers:read` | List printers and inspect their capabilities |
| `documents:write` | Upload a document or include one in a print request |
| `print_jobs:write` | Submit print jobs |
| `print_jobs:read` | Check job status |

## Usage

### List your printers

Start with `printers:read`. The SDK fetches each page as needed without submitting a job.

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

Reuse each client for one account and permission set. The SDK obtains and renews OAuth tokens automatically.

### Prepare to print

Start `print.rb` with this client, then add the examples you need. Generate and save a unique idempotency key for each intended job before the first attempt.

```ruby
require "cloudprint_sdk"

client = CloudPrintSDK.account(
  client_id: ENV.fetch("CLOUDPRINT_CLIENT_ID"),
  client_secret: ENV.fetch("CLOUDPRINT_CLIENT_SECRET"),
  scopes: %w[documents:write print_jobs:write]
)

jobs = client.print_jobs
```

**Each command with `--submit` sends one real job.** Check the printer and document first. Keep the returned job ID for status checks.

### Print a PDF

Set `CLOUDPRINT_PRINTER_ID` and `CLOUDPRINT_IDEMPOTENCY_KEY`. Run `ruby print.rb pdf --submit` with a small `invoice.pdf` in the current directory. For large files, [stream the upload first](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/printing.md#stream-a-large-pdf).

```ruby
if ARGV == ["pdf", "--submit"]
  job = jobs.from_file(printer_id: ENV.fetch("CLOUDPRINT_PRINTER_ID"),
    path: "invoice.pdf", idempotency_key: ENV.fetch("CLOUDPRINT_IDEMPOTENCY_KEY"))
  puts job.print_job_id
end
```

### Print a PDF from a URL

Set `CLOUDPRINT_PRINTER_ID`, `PUBLIC_PDF_URL` and `RECEIPT_KEY`. CloudPrint fetches the PDF over public HTTPS on port 443. Keep signed URLs out of logs. Run `ruby print.rb url --submit`.

```ruby
if ARGV == ["url", "--submit"]
  job = jobs.from_url(printer_id: ENV.fetch("CLOUDPRINT_PRINTER_ID"),
    url: ENV.fetch("PUBLIC_PDF_URL"), idempotency_key: ENV.fetch("RECEIPT_KEY"))
  puts job.print_job_id
end
```

### Print a ZPL shipping label

Choose a printer that accepts RAW ZPL commands. Set `LABEL_PRINTER_ID` and `LABEL_KEY`. Run `ruby print.rb zpl --submit` with `label.zpl` in the current directory.

```ruby
if ARGV == ["zpl", "--submit"]
  job = jobs.from_file(printer_id: ENV.fetch("LABEL_PRINTER_ID"),
    path: "label.zpl", language: "zpl", intent: "shipping_label",
    idempotency_key: ENV.fetch("LABEL_KEY"))
  puts job.print_job_id
end
```

### Check job status

Set `PRINT_JOB_ID` to the returned job ID. If you poll, wait between requests and stop when `job.terminal?` returns `true`.

```ruby
require "cloudprint_sdk"

client = CloudPrintSDK.account(
  client_id: ENV.fetch("CLOUDPRINT_CLIENT_ID"),
  client_secret: ENV.fetch("CLOUDPRINT_CLIENT_SECRET"),
  scopes: %w[print_jobs:read]
)

begin
  job = client.print_jobs.get(ENV.fetch("PRINT_JOB_ID"))
  puts [job.status, job.failure_reason].compact.join("  ")
rescue CloudPrintSDK::APIError => error
  warn [error.status, error.error_code || error.error, error.request_id].compact.join(" ")
  warn "Retry-After: #{error.retry_after}" if error.retry_after
  raise
end
```

| Status | Meaning |
| --- | --- |
| `pending` | Waiting for an agent |
| `reserved` | An agent has claimed the job |
| `printing` | The agent is processing the job |
| `printed` | The operating system accepted the job into its print queue |
| `failed` | Printing failed. Check `job.failure_reason` when available |
| `cancelled` | The job was cancelled |

A `printed` status cannot confirm physical output.

### Errors and retries

After a timeout or lost response, the server may already have accepted the job. Check the original job before retrying. Reuse the **same key, printer, document and options** for an exact retry. Keep file and URL contents unchanged. A new key can print a second copy.

On HTTP 429, respect `error.retry_after` when supplied. The SDK never retries network failures automatically. See [errors and retries](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/printing.md#errors-and-retries) for token renewal and request replay.

## Developer Platform

Register an application in the [Developer Portal](https://developer.cloudprint.me/). Keep the RSA private key on your server or [sign with a KMS or HSM](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/platform.md#sign-with-a-kms-or-hsm).

- [Connect existing accounts](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/platform.md#connect-an-existing-account) so customers can authorize your application to print through their accounts.
- [Provision Managed Accounts](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/platform.md#managed-accounts) to create accounts for customers and invite them to connect computers.

## Documentation

- [Printing guide](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/printing.md) · [Command-line examples](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/printing.md#command-line-examples) · [Developer Platform](https://cloudprint.me/docs/developer-platform/)
- [API reference](https://cloudprint.me/docs/api/v1/) · [API explorer](https://cloudprint.me/docs/api/v1/explorer/) · [OpenAPI](https://public-api.cloudprint.me/openapi.json)
- [Changelog](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/CHANGELOG.md)

## Support

[Open an issue](https://github.com/cloudprint-me/cloudprint-ruby/issues) to report a bug or request a feature. For vulnerabilities, follow the [security policy](https://github.com/cloudprint-me/.github/blob/main/SECURITY.md).

## License

[MIT](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/LICENSE)
