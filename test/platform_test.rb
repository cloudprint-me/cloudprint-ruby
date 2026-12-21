# frozen_string_literal: true

require_relative "test_helper"
require "pp"

class PlatformTest < SDKTest
  def test_single_resource_replies_cannot_switch_relationship_or_invitation
    view = response(sample("PartnerManagedAccountView"))
    invitation = response(sample("PartnerAgentEnrollment"))
    accounts = application(sequence(view, view, view, view, invitation, view)).managed_accounts
    assert_raises(InvalidResponse) { accounts.get(OTHER) }
    assert_raises(InvalidResponse) { accounts.suspend(OTHER) }
    assert_raises(InvalidResponse) { accounts.resume(OTHER) }
    assert_raises(InvalidResponse) { accounts.close(OTHER) }
    assert_raises(InvalidResponse) { accounts.invitations(ID).get(OTHER) }
    assert_equal ID, accounts.get(ID.upcase).relationship_id
    assert_equal 6, @requests.size
  end

  def test_external_reference_pins_provisioning_and_exact_lookup_to_one_customer
    account = sample("PartnerManagedAccountView", "external_customer_id" => "customer")
    single = response({"data" => [account], "next_cursor" => nil})
    duplicate = response({"data" => [account, account], "next_cursor" => nil})
    accounts = application(sequence(response(account), single, duplicate, single)).managed_accounts
    assert_raises(InvalidResponse) do
      accounts.create(external_customer_id: "other", name: "Shop", return_uri: CALLBACK, state: "state", idempotency_key: "id")
    end
    assert_raises(InvalidResponse) { accounts.list(external_customer_id: "other") }
    assert_raises(InvalidResponse) { accounts.list(external_customer_id: "customer") }
    assert_equal ID, accounts.list(external_customer_id: " customer ").first.relationship_id
    assert_equal 4, @requests.size
  end

  def test_managed_account_cursor_is_a_uuid_and_cannot_loop_by_changing_case
    page = ->(cursor) { response({"data" => [sample("PartnerManagedAccountView")], "next_cursor" => cursor}) }
    accounts = application(sequence(page.call(ID), page.call("invalid"), page.call(ID))).managed_accounts
    assert_raises(InvalidResponse) { accounts.each_page(cursor: ID.upcase).first }
    assert_raises(InvalidResponse) { accounts.each_page.first }
    assert_raises(InvalidResponse) { accounts.each_page(external_customer_id: "shop").first }
    assert_equal 3, @requests.size
  end

  def test_managed_pages_preserve_exact_lookup_and_scope_relationships
    view = sample("PartnerManagedAccountView", "external_customer_id" => "A&B")
    first = response({"data" => [sample("PartnerManagedAgent")], "next_cursor" => OTHER})
    last = response({"data" => [sample("PartnerManagedAgent")], "next_cursor" => nil})
    accounts = application(sequence(response({"data" => [view], "next_cursor" => nil}), first, last)).managed_accounts
    assert_equal [ID], accounts.each(external_customer_id: "A&B").map(&:relationship_id)
    assert_equal "external_customer_id=A%26B", URI(@requests.first.url).query
    assert_equal [OTHER, nil], accounts.agents(ID).each_page.map(&:next_cursor)
    assert_equal "/partner-api/v1/accounts/#{ID}/agents", URI(@requests.last.url).path
    assert_equal "cursor=#{OTHER}", URI(@requests.last.url).query
  end

  def test_consent_uses_registered_url_and_round_trips_state
    app = application(sequence)
    url = app.authorization_url(redirect_uri: CALLBACK, state: "a+b=/&", permissions: GRANTS)
    assert_equal "my.cloudprint.me", URI(url).host
    assert_equal "/app/installations/new", URI(url).path
    assert_equal({"client_id" => "cp_app_shop", "redirect_uri" => CALLBACK, "state" => "a+b=/&",
                  "permissions" => "printers:read"}, URI.decode_www_form(URI(url).query).to_h)
    %w[localhost 127.0.0.1 [::1]].each do |host|
      app.authorization_url(redirect_uri: "http://#{host}:3000/cb", state: "s", permissions: GRANTS)
    end
    %w[http://intranet https://user@shop.example https://shop.example/#fragment https://shop.example/?%73tate=s].each do |uri|
      assert_raises(ArgumentError) { app.authorization_url(redirect_uri: uri, state: "s", permissions: GRANTS) }
    end
  end

  def test_callbacks_accept_only_expected_state_known_results_and_valid_ids
    query = {"state" => "saved", "installation_id" => ID.upcase, "agent_id" => OTHER}
    %w[installed permissions_updated].each do |action|
      assert_equal ID, Callback.installation(query.merge("setup_action" => action), expected_state: "saved")
    end
    assert_nil Callback.installation(query.merge("setup_action" => "cancelled"), expected_state: "saved")
    assert_nil Callback.onboarding(query.merge("result" => "expired"), expected_state: "saved")
    assert_equal OTHER, Callback.onboarding(query.merge("result" => "ready"), expected_state: "saved")
    [nil, "", ["saved"], "wrong"].each do |value|
      assert_raises(ArgumentError) do
        Callback.onboarding({"result" => "expired", "state" => value}, expected_state: "saved")
      end
    end
    assert_raises(ArgumentError) { Callback.installation(query, expected_state: "saved") }
    assert_raises(ArgumentError) { Callback.onboarding(query, expected_state: "saved") }
    assert_raises(ArgumentError) do
      Callback.onboarding(query.merge("result" => "ready", "agent_id" => "../"), expected_state: "saved")
    end
  end

  def test_managed_replay_preserves_body_and_uses_a_fresh_assertion
    url = "https://connect.example/setup#token=invitation-secret"
    created = sample("PartnerManagedAccount", "agent_onboarding_url" => url, "external_customer_id" => "x")
    http = sequence(response(created, status: 201), response(created), response(sample("PartnerIssuedAgentEnrollment",
      "agent_onboarding_url" => url), status: 201))
    app = application(http)
    managed = app.managed_accounts
    args = {return_uri: CALLBACK, state: "private-state", idempotency_key: "a" * 200}
    accounts = Array.new(2) { managed.create(**args, external_customer_id: "x", name: "Shop") }
    invite = managed.invitations(ID).create(**args.merge(idempotency_key: "desk"), replaces_enrollment_id: OTHER)
    assert_equal url, accounts.first.agent_onboarding_url
    assert_equal url, invite.agent_onboarding_url
    assert_equal @requests.first.body, @requests[1].body
    assert_equal "a" * 200, @requests[1].headers["Idempotency-Key"]
    refute_equal assertion(@requests[0])["jti"], assertion(@requests[1])["jti"]
    assert_equal({"replaces_enrollment_id" => OTHER, "agent_onboarding" => {"return_uri" => CALLBACK, "state" => "private-state"}},
      JSON.parse(@requests.last.body))
    [app, managed, *accounts, invite, *@requests].each do |object|
      output = [object.inspect, object.to_s, object.pretty_inspect].join
      refute_match(/invitation-secret|private-state|PRIVATE KEY|Bearer/, output)
    end
  end

  def test_managed_readiness_depends_on_status_and_counts
    view = sample("PartnerManagedAccountView", "status" => "active", "agent_onboarding_url" => nil)
    health = view.fetch("health")
    app = application(sequence(response(view), response(view.merge("status" => "suspended")),
      response(view.merge("health" => health.merge("online_printer_count" => 0))),
      response(view.merge("health" => health.merge("online_agent_count" => 0)))))
    assert app.managed_accounts.get(ID).ready_to_print?
    3.times { refute app.managed_accounts.get(ID).ready_to_print? }
  end

  def test_managed_health_accepts_database_timestamps_and_preserves_the_offset
    view = sample("PartnerManagedAccountView", "status" => "active", "agent_onboarding_url" => nil)
    view["health"]["last_seen_at"] = "2026-03-15 12:00:00.234567+03"
    page = {"data" => [view], "next_cursor" => nil}
    accounts = application(sequence(response(view), response(page))).managed_accounts

    [accounts.get(ID), accounts.list.first].each do |account|
      seen = account.health.last_seen_at
      assert_equal "2026-03-15T12:00:00.234567+03:00", seen.iso8601(6)
      assert seen.frozen?
      assert account.ready_to_print?
    end
  end

  def test_invalid_or_ambiguous_dates_are_not_silently_normalized
    ["2026-02-31T12:00:00Z", "2026-03-15T12:00:00"].each do |date|
      app = application(sequence(response(sample("PartnerUsage", "starts_at" => date))))
      assert_raises(InvalidResponse) { app.usage }
    end
  end

  def test_invalid_inputs_never_call_partner_api
    accounts = application(sequence).managed_accounts
    assert_raises(ArgumentError) { accounts.list(external_customer_id: "a", cursor: ID) }
    invites = accounts.invitations(ID)
    args = {state: "a", return_uri: CALLBACK, idempotency_key: "valid"}
    [{return_uri: "#{CALLBACK}&agent_id=x"}, {return_uri: "http://host"}, {state: "\r"},
      {state: "я" * 257}, {idempotency_key: "a" * 201}, {name: ""}, {replaces_enrollment_id: "bad"}].each do |invalid|
      assert_raises(ArgumentError) { invites.create(**args.merge(invalid)) }
    end
    assert_empty @requests
  end
end
