# frozen_string_literal: true

module Jobs
  class KeycloakGroupSync < ::Jobs::Scheduled
    every 15.minutes

    def execute(_args)
      return unless SiteSetting.keycloak_group_sync_enabled
      ::KeycloakGroupSync::Syncer.run
    end
  end
end
