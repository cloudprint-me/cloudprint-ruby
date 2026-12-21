# frozen_string_literal: true

module CloudPrintSDK
  module Callback
    module_function

    def installation(params, expected_state:)
      verify(params, expected_state, 1024)
      case params["setup_action"]
      when "installed", "permissions_updated"
        Validation.uuid(params["installation_id"])
      when "cancelled"
        nil
      else
        raise ArgumentError, "Unknown installation result"
      end
    end

    def onboarding(params, expected_state:)
      verify(params, expected_state, 512)
      case params["result"]
      when "ready"
        Validation.uuid(params["agent_id"])
      when "expired"
        nil
      else
        raise ArgumentError, "Unknown onboarding result"
      end
    end

    def onboarding_fields(return_uri, state)
      {return_uri: Validation.redirect(return_uri, onboarding: true), state: Validation.state(state, max: 512)}
    end

    def verify(params, expected, max)
      Validation.state(expected, max: max)
      actual = params["state"]
      unless actual.is_a?(String) && actual.bytesize <= max && OpenSSL.secure_compare(expected, actual)
        raise ArgumentError, "Invalid callback state"
      end
    end
    private_class_method :verify
  end
end
