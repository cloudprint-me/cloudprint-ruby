# frozen_string_literal: true

module CloudPrintSDK
  def self.bearer(access_token:, api_url: API::DEFAULT_URL, transport: Transport.new, request_id: nil)
    raise ArgumentError, "Invalid bearer access token" unless Validation.bearer_token?(access_token)

    Client.new(BearerToken.new(access_token.dup.freeze), api_url: api_url, transport: transport, request_id: request_id)
  end

  def self.account(client_id:, client_secret:, scopes: nil, api_url: API::DEFAULT_URL,
    transport: Transport.new, request_id: nil)
    options = {api_url: api_url, transport: transport, request_id: request_id}
    grants = Validation.grants(scopes) unless scopes.nil?
    client_id = Validation.text(client_id, "client ID")
    form = URI.encode_www_form({
      grant_type: "client_credentials",
      client_id: client_id,
      client_secret: Validation.text(client_secret, "client secret"),
      scope: grants&.join(" ")
    }.compact).freeze
    oauth = API.new(**options)
    tokens = Tokens.new do
      data = oauth.request("POST", "/oauth/token", body: form, content_type: "application/x-www-form-urlencoded")
      AccessToken.parse(data, requested: grants)
    end
    Client.new(tokens, client_id: client_id, **options)
  end

  class Client
    include Redacted

    attr_reader :printers, :agents, :documents, :print_jobs

    def initialize(tokens, client_id: nil, **options)
      @tokens = tokens
      @client_id = client_id
      @api = API.new(**options, auth: tokens)
      @printers = Collection.new(@api, "/api/v1/printers", Printer, "printers")
      @agents = Collection.new(@api, "/api/v1/agents", Agent, "agents")
      @documents = Documents.new(@api)
      @print_jobs = PrintJobs.new(@api)
    end

    def access_token
      @tokens.fetch
    end

    def me
      @api.get("/api/v1/me") { |data, token| verified_context(data, token) }
    end

    private

    def verified_context(data, token)
      context = AccountContext.parse(data)
      case context.authorization_mode
      when "app_installation"
        Record.invalid unless context.installation_id
        Record.invalid unless data.key?("application_id") && data.key?("application_name")
        grants = context.permissions
      when "client_credentials"
        Record.invalid if context.installation_id
        Record.invalid unless data.key?("client_app_id") && data.key?("client_app_name")
        Record.invalid if @client_id && context.client_app_id && !context.client_app_id.casecmp?(@client_id)
        grants = context.scopes
      end
      Record.invalid unless grants && !grants.empty? && grants.uniq == grants
      return context if token.is_a?(BearerToken)

      Record.invalid unless context.installation_id == token.installation_id
      Record.invalid if token.installation_id && context.account_id != token.account_id
      Record.invalid unless grants.sort == token.permissions.sort
      context
    end
  end

  class Application
    include Redacted

    attr_reader :managed_accounts

    def initialize(client_id:, key_id:, private_key: nil, signer: nil, account_url: "https://my.cloudprint.me",
      api_url: API::DEFAULT_URL, audience_origin: API::DEFAULT_URL, transport: Transport.new, request_id: nil)
      @client_id = Validation.text(client_id, "application client ID")
      @account_url = Validation.origin(account_url)
      origin = Validation.origin(api_url)
      key = SigningKey.new(@client_id, key_id, private_key, audience_origin, signer: signer)
      @options = {api_url: origin, transport: transport, request_id: request_id&.dup&.freeze}.freeze
      @api = API.new(**@options, auth: key)
      @managed_accounts = ManagedAccounts.new(@api)
    end

    def authorization_url(redirect_uri:, state:, permissions:)
      query = URI.encode_www_form(client_id: @client_id, redirect_uri: Validation.redirect(redirect_uri),
        state: Validation.state(state), permissions: Validation.grants(permissions).join(" "))
      "#{@account_url}/app/installations/new?#{query}"
    end

    def installation(installation_id, permissions: nil, expected_account_id: nil)
      id = Validation.uuid(installation_id)
      account = Validation.uuid(expected_account_id) unless expected_account_id.nil?
      grants = Validation.grants(permissions) unless permissions.nil?
      path = "/developer-api/v1/app-installations/#{id}/access-tokens"
      tokens = Tokens.new do
        data = @api.post(path, grants ? {permissions: grants} : {})
        token = AccessToken.parse(data, requested: grants, installation_id: id, account_id: account)
        account ||= token.account_id
        token
      end
      Client.new(tokens, **@options)
    end

    def usage(period: nil)
      if !period.nil? && !(period.is_a?(String) && period.match?(/\A\d{4}-(?:0[1-9]|1[0-2])\z/))
        raise ArgumentError, "Expected period YYYY-MM"
      end
      Usage.parse(@api.get("#{API::PARTNER}/usage", period: period))
    end
  end
end
