# Public API

All names below are in `CloudPrintSDK`. The client is synchronous. Responses use immutable Ruby Data objects with named readers matching the [wire schema](https://public-api.cloudprint.me/openapi.json). The [model definitions](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/lib/cloudprint_sdk/models.rb) list every field. UUIDs are lowercase strings, date-times are frozen `Time` objects, and enum values are strings. JSON integers remain integers. Decimal numbers use Float. Optional absent fields and explicit nulls on nullable fields return `nil`. Malformed required fields raise `InvalidResponse`. Unknown fields are ignored.

## Construction and credentials

- `CloudPrintSDK.account(client_id:, client_secret:, scopes: nil, **options) → Client` uses OAuth client credentials. Token requests use form encoding.
- `CloudPrintSDK.bearer(access_token:, **options) → Client` copies a ready Print API token. Supply just the token without the Bearer prefix. No token request, refresh, automatic retry or shared cache is involved.
- `Application.new(client_id:, key_id:, private_key: nil, signer: nil, account_url: "https://my.cloudprint.me", audience_origin: "https://public-api.cloudprint.me", **options)` accepts a Developer Application client ID, key UUID and exactly one signing method. Use an unencrypted RSA private key PEM (at least 2048 bits) or a callable external signer.
- `Downloads.new(**options)` accesses the public catalog without credentials.

All constructors accept the following options.

| Keyword | Default | Purpose |
| --- | --- | --- |
| `api_url:` | `https://public-api.cloudprint.me` | Trusted HTTPS origin without path, credentials, query or fragment |
| `request_id:` | `nil` | Optional non-secret correlation ID sent as X-Request-Id, 1–128 characters from letters, digits, dot, underscore, colon and hyphen |
| `transport:` | `Transport.new` | An HTTP adapter implementing the contract below |

`Client#access_token` obtains or reuses an `AccessToken` with `value`, `expires_in` (original lifetime in seconds), `permissions`, `installation_id` and `account_id`. The last two are nil for OAuth. For a supplied token it returns a `BearerToken` with only `value`. Treat the raw token, any URLs containing state, invitation responses and their `to_h` output as secrets. The SDK performs no logging.

Reuse a client for one customer and permission set. A client owns its cache and synchronizes refresh within the process. It renews up to 30 seconds before expiry. Different clients never share tokens. Create clients after forking. Supply a thread-safe adapter when sharing clients between threads.

Use arrays of distinct strings for scopes and permissions. Allowed values are `agents:read`, `printers:read`, `documents:write`, `print_jobs:write` and `print_jobs:read`. Omit the list to use the full effective set where optional. An empty list is invalid.

### Bring your own access token

If your service already holds a Print API token, create a separate client for it. The SDK does not refresh it or retry a 401. Each explicit call uses the supplied token. Create another client when the token changes.

```ruby
require "cloudprint_sdk"

token_client = CloudPrintSDK.bearer(access_token: ENV.fetch("CLOUDPRINT_ACCESS_TOKEN"))
context = token_client.me
puts context.account_name
if (context.permissions || context.scopes).include?("agents:read")
  token_client.agents.each { |agent| puts [agent.name, agent.status].join(" ") }
end
```

### API URL and JWT audience

The default API URL is `https://public-api.cloudprint.me`. Setting `api_url: "https://gateway.example.test:8443"` changes only HTTP routing. Developer Application JWTs still use the default origin for `aud`. The gateway receives JWTs and access tokens, so load URLs only from trusted configuration. Never accept them from end users.

For an independent environment, pass its HTTPS origin as `audience_origin:` to `CloudPrintSDK::Application.new` along with that environment’s signing credentials. The SDK appends the required path. This option leaves the API and consent URLs unchanged.

## Printing

| Client method | Result |
| --- | --- |
| `me` | AccountContext with account identity, authorization mode and scopes or installation permissions |
| `agents.list` | Page of Agent records with update information |
| `printers.list` | Page of Printer records with PrinterCapabilities, PrinterEndpoint and PrinterStatusEvidence |
| `documents.upload(path:, language: nil)` | Document, including document_id and size_bytes |
| `documents.upload_io(io:, filename:, language: nil)` | Document, streamed from a caller-owned binary IO supporting read(length) |
| `print_jobs.list` | Page of PrintJob records |
| `print_jobs.get(print_job_id)` | PrintJob |
| `print_jobs.create(document_id:, **job)` | PrintJob for an uploaded document |
| `print_jobs.from_url(url:, filename: nil, language: nil, **job)` | PrintJob from a public HTTPS URL on port 443 |
| `print_jobs.from_base64(base64:, filename: nil, language: nil, **job)` | PrintJob from standard padded Base64 with no whitespace |
| `print_jobs.from_file(path:, language: nil, **job)` | PrintJob from a file, encoded in memory |

`me` validates the response for the reported authorization mode. For SDK-issued tokens it compares permissions, installation and account IDs for application access or scopes and the returned client ID for OAuth access when present. A mismatch raises `InvalidResponse`. For a supplied bearer, compare the returned account to your own tenant mapping before printing.

All submissions require `printer_id:` and `idempotency_key:`. The server allows omission of the key for print requests. The SDK requires one to make recovery explicit. Use 1–128 visible ASCII characters without spaces. A changed payload requires a new key and represents a new operation. Use `language:` only for RAW printer data. Supported values are `tspl`, `zpl`, `cpcl` and `escpos`.

Print options are optional keyword arguments. Omission leaves the defaults to CloudPrint.

| Keyword | Values |
| --- | --- |
| `copies` | Integer 1–99 |
| `intent` | document, shipping_label, product_label, invoice, packing_slip, a4_document, receipt |
| `color_mode` | default, monochrome, color |
| `duplex_mode` | default, simplex, duplex_long_edge, duplex_short_edge |
| `media_width_mm`, `media_height_mm` | Both dimensions together, 1–2000 each |
| `dpi` | Integer 72–2400 |
| `scale_mode` | none, fit |
| `orientation` | default, portrait, landscape |
| `offset_x_mm`, `offset_y_mm` | −2000 to 2000 |
| `margin_top_mm`, `margin_right_mm`, `margin_bottom_mm`, `margin_left_mm` | 0–2000 |

`PrintJob#status` can be pending, reserved, printing, printed, failed or cancelled. `terminal?` covers the last three. Check `failure_reason` when present. A print requires print_jobs:write. Shortcuts that create documents also require documents:write.

## Developer applications

`signer.call(input)` receives a frozen ASCII string containing the Base64url-encoded header and payload separated by a period. Sign that message using RS256 and the key registered under `key_id`. Return raw bytes as an ASCII-8BIT string of the RSA modulus size (at least 256 bytes). The SDK encodes the signature. CloudPrint verifies it. Use a thread-safe signer with its own deadline if you share an application across threads. Never log the input or signature.

| Application method | Result |
| --- | --- |
| `authorization_url(redirect_uri:, state:, permissions:)` | Browser consent URL |
| `installation(installation_id, permissions: nil, expected_account_id: nil)` | Client bound to one installation |
| `managed_accounts` | ManagedAccounts |
| `usage(period: nil)` | Usage with period, starts_at, ends_at, managed_accounts, active_agents and print_jobs. The period is YYYY-MM in UTC and defaults to the current month. |

Use the exact registered redirect URI. HTTPS is required except for consent development on HTTP localhost, 127.0.0.1 or [::1]. Fragments and credentials are invalid. Keep state, installation_id and setup_action out of the redirect URI. Managed onboarding uses an HTTPS return URI without state, agent_id or result. State must be nonempty with no control characters or surrounding whitespace. Maximum lengths are 1024 bytes for consent and 512 for onboarding.

Pass decoded string-keyed callback parameters with duplicate keys rejected by your web layer. Bind random state to a single browser session, tenant and pending action. Consume it once in the application. The helpers compare state in constant time.

- `Callback.installation(params, expected_state:)` returns a UUID for installed or permissions_updated, and nil for cancelled.
- `Callback.onboarding(params, expected_state:)` returns an agent UUID for ready, and nil for expired.

Always verify the server resources in the context of the authenticated customer. Provide the expected account UUID when known. The SDK checks it locally before caching the installation token and pins the account on subsequent renewals. It never sends an account ID in the token request.

Each Developer Platform request uses a fresh RS256 assertion with a random `jti` and a 120-second lifetime. The SDK builds `aud` from `audience_origin:` and either `/partner-api/v1` for Managed Accounts or `/developer-api/v1/app-installations/{installation_id}/access-tokens` for an installation token. Supply only a trusted HTTPS origin without credentials, path, query or fragment. Changing `api_url:` or `account_url:` leaves the audience unchanged.

## Managed accounts

Use the application's `managed_accounts` resource. Persist IDs before forwarding the full one-time invitation link privately. Use distinct idempotency keys of 1–200 visible ASCII characters without spaces.

| Method | Result |
| --- | --- |
| `create(external_customer_id:, name:, return_uri:, state:, idempotency_key:, permissions: nil)` | ManagedAccount with initial enrollment and invitation URL |
| `get(relationship_id)` | ManagedAccount with health |
| `list(external_customer_id: nil, limit: nil, cursor: nil)` | Page of ManagedAccount records with health. Exact lookup forbids a cursor. |
| `suspend(relationship_id)`, `resume(relationship_id)`, `close(relationship_id)` | Updated ManagedAccount. Closing ends the relationship. |
| `invitations(relationship_id).create(return_uri:, state:, idempotency_key:, name: nil, replaces_enrollment_id: nil)` | IssuedInvitation with agent_enrollment_id, agent_onboarding_url, expires_at and status |
| `invitations(relationship_id).get(enrollment_id)` | Invitation with status pending, claimed, expired or revoked |
| `invitations(relationship_id).list` | Page of Invitation records |
| `invitations(relationship_id).revoke(enrollment_id)` | nil |
| `agents(relationship_id).list` | Page of ManagedAgent records |
| `agents(relationship_id).revoke(agent_id)` | nil |

`ManagedAccount#ready_to_print?` requires active status and positive online agent and printer counts. It returns false when health was omitted. Fetch the complete account to refresh health. Check a particular printer separately.

## Pagination

Each collection implements Enumerable. `list(limit: nil, cursor: nil)` returns an enumerable Page with frozen `items`, `empty?` and nullable `next_cursor`. Use `each(limit: nil, cursor: nil)` for records or `each_page(limit: nil, cursor: nil)` for pages. Both return lazy Enumerators without a block and accept the same filters as `list`. Use `break` or stop consuming the enumerator to avoid further requests. Page sizes are 1–100. Keep cursors opaque and reuse them only on the same collection. Repeated cursors raise InvalidResponse before the offending page is yielded.

## Downloads

`Downloads#releases` returns a ReleaseCatalog with available, channel, releases and optional unavailable_reason. Each Release contains Installer records. `download(filename) { |bytes| ... }` yields binary chunks and returns nil. Supply a filename from the catalog. A required block keeps the connection lifetime explicit. The SDK closes the HTTP connection, including on exceptions. The caller owns the output IO, discards partial files and verifies size_bytes and sha256.

### Download an installer

No credentials are required. Select the appropriate platform and architecture. Stream to a temporary file and verify its size and checksum before moving it to a new destination.

```ruby
require "cloudprint_sdk"
require "tempfile"

downloads = CloudPrintSDK::Downloads.new
installers = downloads.releases.releases.flat_map(&:installers)
installer = installers.find { |i| i.filename == ENV.fetch("INSTALLER_FILENAME") }
raise "Installer unavailable" unless installer

destination = ENV.fetch("INSTALLER_DESTINATION")
Tempfile.create("cloudprint", File.dirname(destination)) do |file|
  file.binmode
  digest = OpenSSL::Digest::SHA256.new
  downloads.download(installer.filename) do |chunk|
    digest.update(chunk)
    file.write(chunk)
  end
  raise "Incomplete download" unless file.size == installer.size_bytes && digest.hexdigest == installer.sha256
  file.close
  File.link(file.path, destination)
end
```

## HTTP and exceptions

The SDK checks identifiers on individual job, managed account and invitation responses. A print response must match the requested printer and any supplied document ID. An exact customer lookup can return at most one matching account. A mismatch raises `InvalidResponse` without retrying the operation. For writes, reconcile the original request before submitting anything else.

`Transport.new(open_timeout: 5, read_timeout: 60, write_timeout: 60)` accepts positive seconds for connection setup and individual reads and writes. The default uses Net::HTTP with TLS verification, no environment proxy, no redirect following and no network retries. It opens one connection per request.

A custom transport implements `call(request, &block)` and returns `Response.new(status:, headers:, body:)` or an equivalent object with those readers. Request readers are `method` (uppercase string), `url`, `headers` and `body` (nil, String or binary multipart stream supporting bounded reads). Return an integer status and a hash mapping HTTP field names to single-line string values. Malformed headers raise `InvalidResponse` before any retry. For downloads, yield chunks only on HTTP 200 and return a nil body. Otherwise return the response body as a string. Never log the arguments, forward credentials, mutate the body or retry internally.

All SDK failures inherit from `Error`. Invalid arguments raise Ruby ArgumentError. File access and consumer block errors propagate directly.

| Exception | Meaning |
| --- | --- |
| `APIError` | Non-success HTTP reply, with integer status and nullable string error, error_code, request_id and retry_after (valid delay in seconds or HTTP date) |
| `AuthenticationError`, `ForbiddenError`, `NotFoundError` | 401, 403, 404 |
| `ConflictError`, `ValidationError`, `RateLimitError` | 409, 422, 429 |
| `ServerError` | HTTP 5xx |
| `InvalidResponse` | Malformed HTTP response or inconsistent success data, including invalid UTF-8 in text fields |
| `SigningError` | Signing failed, returned invalid bytes or took too long for the assertion to remain valid |
| `TransportError` | Network or adapter failure. A write may have succeeded. |

A Print API 401 invalidates only the rejected SDK-issued token. One retry uses the same payload and idempotency key. For uploads the IO must support pos and seek back to the initial position. A non-seekable IO is never replayed. Token issuance, signed requests and calls with a supplied bearer never retry automatically. A later explicit call with a bearer uses the same token. Back off on transient failures and preserve the original business request across manual retries.
