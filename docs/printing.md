# Printing from Ruby

[Install the SDK and list your printers](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/README.md#install-and-try-it-offline) first. Use the printer ID from your account. Check the printer's `capabilities`, `endpoint` and `status_evidence` before choosing media and [print options](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/api.md#printing).

## Set up the client

Create an [Account API Client](https://cloudprint.me/docs/api/authentication/) with the scopes you need. The following client can upload documents, submit jobs and check their status. For a customer's account, use an [installation client](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/platform.md#connect-an-existing-account) with the same permissions.

```ruby
require "cloudprint_sdk"

client = CloudPrintSDK.account(
  client_id: ENV.fetch("CLOUDPRINT_CLIENT_ID"),
  client_secret: ENV.fetch("CLOUDPRINT_CLIENT_SECRET"),
  scopes: %w[documents:write print_jobs:write print_jobs:read]
)
jobs = client.print_jobs
printer_id = ENV.fetch("CLOUDPRINT_PRINTER_ID")
```

**Choose one submission example.** Save a unique key for that job before the first request. Set `CLOUDPRINT_ALLOW_WRITES=yes` only for the selected snippet. Each submission sends a real job. Save its returned ID immediately.

## Print a small PDF

Set `CLOUDPRINT_IDEMPOTENCY_KEY` to the saved key. `from_file` reads the file into memory and sends one Base64 request.

```ruby
raise "Writes disabled" unless ENV.fetch("CLOUDPRINT_ALLOW_WRITES", nil) == "yes"
job = jobs.from_file(
  printer_id: printer_id, path: "invoice.pdf", intent: "invoice",
  idempotency_key: ENV.fetch("CLOUDPRINT_IDEMPOTENCY_KEY")
)
puts job.print_job_id
```

## Stream a large PDF

Upload the document once and save the returned ID. The SDK closes files it opens.

```ruby
raise "Writes disabled" unless ENV.fetch("CLOUDPRINT_ALLOW_WRITES", nil) == "yes"
document = client.documents.upload(path: "batch.pdf")
puts document.document_id
```

Save the returned ID as `BATCH_DOCUMENT_ID` with a separate `BATCH_KEY`. For a retry, load both saved values and repeat only the submission.

```ruby
raise "Writes disabled" unless ENV.fetch("CLOUDPRINT_ALLOW_WRITES", nil) == "yes"
batch = jobs.create(printer_id: printer_id, document_id: ENV.fetch("BATCH_DOCUMENT_ID"),
  idempotency_key: ENV.fetch("BATCH_KEY"))
puts batch.print_job_id
```

## Print a RAW label

Use a printer that supports the selected language. RAW supports `zpl`, `tspl`, `cpcl` and `escpos`. Omit `language:` for PDF. This example uses a 58 × 40 mm label and a 203 dpi printer.

```ruby
raise "Writes disabled" unless ENV.fetch("CLOUDPRINT_ALLOW_WRITES", nil) == "yes"
label = jobs.from_base64(
  printer_id: ENV.fetch("LABEL_PRINTER_ID"),
  base64: [File.binread("label.zpl")].pack("m0"), language: "zpl", filename: "label.zpl",
  intent: "shipping_label", media_width_mm: 58, media_height_mm: 40, dpi: 203,
  idempotency_key: ENV.fetch("LABEL_KEY")
)
puts label.print_job_id
```

If you already have a binary IO, you can upload it separately. `upload_io` reads from the current position. The caller owns the IO and closes it. Keep the content unchanged during upload.

```ruby
raise "Writes disabled" unless ENV.fetch("CLOUDPRINT_ALLOW_WRITES", nil) == "yes"
uploaded = File.open("label.zpl", "rb") do |io|
  client.documents.upload_io(io: io, filename: "label.zpl", language: "zpl")
end
puts uploaded.document_id
```

## Print from a URL

Use a public HTTPS URL on port 443. CloudPrint must be able to fetch the document. Keep the URL and document contents stable across retries.

```ruby
raise "Writes disabled" unless ENV.fetch("CLOUDPRINT_ALLOW_WRITES", nil) == "yes"
receipt = jobs.from_url(printer_id: printer_id, url: ENV.fetch("PUBLIC_PDF_URL"),
  idempotency_key: ENV.fetch("RECEIPT_KEY"))
puts receipt.print_job_id
```

## Check job status

Use the saved job ID. `printed`, `failed` and `cancelled` are terminal. A `printed` job has reached the operating system. Paper output can still fail.

```ruby
current = jobs.get(ENV.fetch("PRINT_JOB_ID"))
puts [current.print_job_id, current.status, current.terminal?].join(" ")
```

## Browse jobs

```ruby
page = client.print_jobs.list(limit: 25)
page.each { |job| puts job.status }
more = client.print_jobs.list(cursor: page.next_cursor, limit: 25) if page.next_cursor

recent = client.print_jobs.each(limit: 25).lazy.select(&:terminal?).take(5).to_a
client.print_jobs.each_page(limit: 25) do |jobs_page|
  puts jobs_page.items.size
  break if jobs_page.any?(&:terminal?)
end
```

`list` fetches one page. `each` without a block returns an Enumerator and follows cursors as you consume it. `limit` sets the page size. Use `each_page` to process batches. Stop with `break`, `first` or `take` to avoid fetching the next page.

## Errors and retries

```ruby
begin
  jobs.get(ENV.fetch("PRINT_JOB_ID"))
rescue CloudPrintSDK::APIError => error
  warn [error.status, error.error_code || error.error, error.request_id].compact.join(" ")
  raise
end
```

- On HTTP 401 the SDK renews an OAuth or installation token once for a replayable request. A supplied bearer token never triggers a retry.
- On HTTP 429 wait for `error.retry_after` when present. Investigate 409 conflicts and correct 422 input before resubmitting.
- A timeout, server error or unreadable response can leave the outcome unknown. Check the original job before retrying. Reuse its exact payload and key. Changing the key can print a second copy.
- If an upload failed before you saved a document ID, recover the ID or upload again before submitting the print once.

The SDK never follows redirects or automatically retries network failures. See the [exception reference](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/api.md#http-and-exceptions).

## Command-line examples

Run [printing.rb](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/examples/printing.rb) from the SDK root. It requests only the scopes required by each command. The first two commands are read-only.

```sh
ruby examples/printing.rb printers
ruby examples/printing.rb status "$PRINT_JOB_ID"
```

For a real print, set `CLOUDPRINT_PRINTER_ID` and a persisted `CLOUDPRINT_IDEMPOTENCY_KEY`. Run **one** command with `--submit`. Use a new key for each different job. The CLI ignores `CLOUDPRINT_ALLOW_WRITES`.

| Source | Command |
| --- | --- |
| Small PDF | `ruby examples/printing.rb pdf invoice.pdf --submit` |
| RAW label | `ruby examples/printing.rb zpl label.zpl --submit` |
| Public PDF URL | `ruby examples/printing.rb url "$PUBLIC_PDF_URL" --submit` |

The example exits with a nonzero status on failure. It reports API error codes and request IDs without printing response bodies.
