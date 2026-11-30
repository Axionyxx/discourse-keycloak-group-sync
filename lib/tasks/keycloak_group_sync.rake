# frozen_string_literal: true

desc "Run the Keycloak -> Discourse group sync once"
task "keycloak_group_sync:run" => :environment do
  ::KeycloakGroupSync::Syncer.run
end
