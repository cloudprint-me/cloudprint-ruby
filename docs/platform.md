# Developer Platform and Managed Accounts

Use the [Developer Platform](https://cloudprint.me/docs/developer-platform/) to print for customers from your server. For your own printers, start with an [Account API Client](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/README.md#list-your-printers).

## Configure your application

Create an application in the [Developer Portal](https://developer.cloudprint.me/), register the exact redirect URLs and upload an RSA public key. Keep the matching private key on the server. Set the application client ID, key UUID and path to the PEM file. Request only the permissions your application needs.

```ruby
require "cloudprint_sdk"

app = CloudPrintSDK::Application.new(
  client_id: ENV.fetch("CLOUDPRINT_APP_CLIENT_ID"),
  key_id: ENV.fetch("CLOUDPRINT_KEY_ID"),
  private_key: File.binread(ENV.fetch("CLOUDPRINT_KEY_FILE"))
)
permissions = %w[printers:read documents:write print_jobs:write print_jobs:read]
accounts = app.managed_accounts
```

### Sign with a KMS or HSM

Pass a callable instead of `private_key:` to keep the private key in your signing service. The SDK supplies a frozen JWT signing input and handles the claims and Base64url encoding. Configure the adapter for RS256 (RSA PKCS#1 v1.5 with SHA-256). Pass the original message to a message-signing API, or hash it once for a digest-signing API. Return the raw signature as a binary Ruby string.

```ruby
def remote_application(&sign_rs256)
  CloudPrintSDK::Application.new(
    client_id: ENV.fetch("CLOUDPRINT_APP_CLIENT_ID"),
    key_id: ENV.fetch("CLOUDPRINT_KEY_ID"),
    signer: sign_rs256
  )
end
```

Set a deadline in the adapter. Signing failures and expired assertions raise `CloudPrintSDK::SigningError` before the SDK sends a request.

## Connect an existing account

Generate a fresh random state. Store it with the authenticated tenant, browser session and pending operation. Redirect the browser to the returned URL.

```ruby
state = SecureRandom.hex(32)
consent_url = app.authorization_url(redirect_uri: ENV.fetch("CLOUDPRINT_REDIRECT_URI"),
  state: state, permissions: permissions)
```

Call this method in your callback handler. Pass string-keyed query parameters and the state consumed atomically from your session store. A cancellation returns `nil`.

```ruby
def connect_customer(app, params, saved_state, permissions)
  id = CloudPrintSDK::Callback.installation(params, expected_state: saved_state)
  return unless id

  customer = app.installation(id, permissions: permissions)
  customer.me
end
```

Confirm the intended account before storing the installation and account IDs against your tenant. For later requests, load both from your authenticated tenant mapping. Never use a browser-supplied ID as proof of access.

```ruby
customer = app.installation(ENV.fetch("SAVED_INSTALLATION_ID"),
  expected_account_id: ENV.fetch("SAVED_ACCOUNT_ID"), permissions: permissions)
customer.printers.each { |printer| puts printer.name }
```

## Managed Accounts

Register the exact HTTPS return URI and set `CLOUDPRINT_RETURN_URI`. Use a stable customer ID. Persist the entire request, including the state, return URL, permissions and key, before sending it. Use fresh single-use states such as `SecureRandom.hex(32)`. The first call creates the account and its first invitation. Set `CLOUDPRINT_ALLOW_WRITES=yes` only for the write you intend to run. After an uncertain response, reuse the exact same request and key. The SDK signs each call with a new assertion.

```ruby
raise "Writes disabled" unless ENV.fetch("CLOUDPRINT_ALLOW_WRITES", nil) == "yes"
return_uri = ENV.fetch("CLOUDPRINT_RETURN_URI")
account = accounts.create(external_customer_id: ENV.fetch("CUSTOMER_ID"),
  name: ENV.fetch("CUSTOMER_NAME"), permissions: permissions, return_uri: return_uri,
  state: ENV.fetch("SAVED_STATE"), idempotency_key: ENV.fetch("PROVISION_KEY"))
relationship_id = account.relationship_id
first_enrollment_id = account.agent_enrollment_id
setup_url = account.agent_onboarding_url
```

Store the relationship ID for administration, the installation and CloudPrint account IDs for printing, and the enrollment ID for this setup attempt. Deliver the entire invitation URL privately, including its fragment. Never log, cache or rebuild it. Use `Cache-Control: private, no-store`. Ordinary reads have no invitation link.

### Invite another computer

For another computer, issue a separate invitation with a new saved state and idempotency key. To replace a pending invitation, also pass `replaces_enrollment_id:` with its ID.

```ruby
raise "Writes disabled" unless ENV.fetch("CLOUDPRINT_ALLOW_WRITES", nil) == "yes"
invitations = accounts.invitations(relationship_id)
invite = invitations.create(return_uri: return_uri, name: "Front desk",
  state: ENV.fetch("NEXT_SAVED_STATE"), idempotency_key: ENV.fetch("INVITATION_KEY"))
next_enrollment_id = invite.agent_enrollment_id
next_url = invite.agent_onboarding_url
```

### Verify the connected computer

On return, consume the saved state for that attempt. Use the relationship and enrollment IDs stored with it to check the exact invitation and live account. Reject duplicate query parameters before calling the helper. It returns an empty list if the invitation expired or the computer has no online printers.

```ruby
def ready_printers(app, params, saved_state, relationship_id, enrollment_id, permissions)
  id = CloudPrintSDK::Callback.onboarding(params, expected_state: saved_state)
  return [] unless id

  accounts = app.managed_accounts
  invitation = accounts.invitations(relationship_id).get(enrollment_id)
  return [] unless invitation.status == "claimed" && invitation.agent_id == id

  account = accounts.get(relationship_id)
  return [] unless account.ready_to_print? && account.installation_id
  return [] unless accounts.agents(relationship_id).any? { |a| a.agent_id == id && a.status == "online" }

  client = app.installation(account.installation_id, expected_account_id: account.cloudprint_account_id,
    permissions: permissions)
  client.printers.select { |printer| printer.agent_id == id && printer.status == "online" }
end
```

### Look up an account and check usage

Use the `accounts` resource from the initial setup to recover an unknown relationship or inspect usage. You can run this lookup without creating an account.

```ruby
matches = accounts.list(external_customer_id: ENV.fetch("CUSTOMER_ID"))
usage = app.usage(period: Time.now.utc.strftime("%Y-%m"))
puts usage.print_jobs
```

## Try the read-only example

With your application credentials configured, run [developer.rb](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/examples/developer.rb) from the SDK root. The `printers` command requires `SAVED_INSTALLATION_ID` and `SAVED_ACCOUNT_ID` for the same customer. The `accounts` and `usage` commands require access to Managed Accounts.

```sh
ruby examples/developer.rb printers
ruby examples/developer.rb accounts
ruby examples/developer.rb usage
```

See [API routing and JWT audience](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/api.md#api-url-and-jwt-audience), [Managed Accounts methods](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/api.md#managed-accounts) and [printing examples](https://github.com/cloudprint-me/cloudprint-ruby/blob/main/docs/printing.md).
