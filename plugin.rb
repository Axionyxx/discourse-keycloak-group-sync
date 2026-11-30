# frozen_string_literal: true

# name: discourse-keycloak-group-sync
# about: Syncs Keycloak group membership into Discourse groups
# version: 0.1.0
# authors: Axionyx
# url: https://github.com/Axionyxx/discourse-keycloak-group-sync
# license: EUPL-1.2

enabled_site_setting :keycloak_group_sync_enabled

module ::KeycloakGroupSync
  PLUGIN_NAME = "discourse-keycloak-group-sync"
end

after_initialize do
  require_relative "lib/keycloak_group_sync/client"
  require_relative "lib/keycloak_group_sync/syncer"
  require_relative "lib/keycloak_group_sync/scheduled_job"
end
