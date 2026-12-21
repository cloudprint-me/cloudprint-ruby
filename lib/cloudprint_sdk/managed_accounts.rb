# frozen_string_literal: true

module CloudPrintSDK
  class ManagedAccounts < Collection
    PATH = "#{API::PARTNER}/accounts"

    def initialize(api)
      super(api, PATH, ManagedAccount)
    end

    def list(limit: nil, cursor: nil, external_customer_id: nil)
      unless external_customer_id.nil?
        external_customer_id = Validation.text(external_customer_id, "external customer ID", max: 160)
        raise ArgumentError, "Exact lookup has no cursor" unless cursor.nil?
      end
      result = page(limit, cursor.nil? ? nil : Validation.uuid(cursor), external_customer_id: external_customer_id)
      if external_customer_id
        Record.invalid if result.next_cursor || result.items.size > 1
        Record.invalid unless result.all? { |account| account.external_customer_id == external_customer_id.strip }
      elsif result.next_cursor
        Record.invalid unless Validation::UUID.match?(result.next_cursor)
      end
      Record.invalid unless result.all?(&:health)
      result
    end

    def get(relationship_id)
      id = Validation.uuid(relationship_id)
      account = ManagedAccount.parse(@api.get("#{PATH}/#{id}"))
      Record.invalid unless account.relationship_id == id && account.health
      account
    end

    def create(external_customer_id:, name:, return_uri:, state:, idempotency_key:, permissions: nil)
      payload = {
        external_customer_id: Validation.text(external_customer_id, "external customer ID", max: 160),
        name: Validation.text(name, "account name", max: 120),
        agent_onboarding: Callback.onboarding_fields(return_uri, state)
      }
      payload[:permissions] = Validation.grants(permissions) unless permissions.nil?

      account = ManagedAccount.parse(@api.post(PATH, payload, key: Validation.key(idempotency_key, max: 200)))
      Record.invalid unless account.external_customer_id == payload[:external_customer_id].strip
      account
    end

    def suspend(relationship_id)
      change_state(relationship_id, "suspend")
    end

    def resume(relationship_id)
      change_state(relationship_id, "resume")
    end

    def close(relationship_id)
      change_state(relationship_id, "close")
    end

    def invitations(relationship_id)
      Invitations.new(@api, "#{path(relationship_id)}/agent-enrollments", Invitation)
    end

    def agents(relationship_id)
      ManagedAgents.new(@api, "#{path(relationship_id)}/agents", ManagedAgent)
    end

    private

    def change_state(relationship_id, action)
      id = Validation.uuid(relationship_id)
      account = ManagedAccount.parse(@api.post("#{PATH}/#{id}/#{action}"))
      Record.invalid unless account.relationship_id == id
      account
    end

    def cursor_key(cursor)
      cursor.downcase
    end

    def path(id)
      "#{PATH}/#{Validation.uuid(id)}"
    end
  end

  class Invitations < Collection
    def create(return_uri:, state:, idempotency_key:, name: nil, replaces_enrollment_id: nil)
      payload = {agent_onboarding: Callback.onboarding_fields(return_uri, state)}
      payload[:name] = Validation.text(name, "agent name", max: 255) unless name.nil?
      payload[:replaces_enrollment_id] = Validation.uuid(replaces_enrollment_id) unless replaces_enrollment_id.nil?
      IssuedInvitation.parse(@api.post(@path, payload, key: Validation.key(idempotency_key, max: 200)))
    end

    def get(enrollment_id)
      id = Validation.uuid(enrollment_id)
      invitation = Invitation.parse(@api.get("#{@path}/#{id}"))
      Record.invalid unless invitation.agent_enrollment_id == id
      invitation
    end

    def revoke(enrollment_id)
      @api.delete("#{@path}/#{Validation.uuid(enrollment_id)}")
    end
  end

  class ManagedAgents < Collection
    def revoke(agent_id)
      @api.delete("#{@path}/#{Validation.uuid(agent_id)}")
    end
  end
end
