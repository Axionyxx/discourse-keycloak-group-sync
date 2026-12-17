# frozen_string_literal: true

module ::KeycloakGroupSync
  class Syncer
    LOG = "[keycloak-group-sync]"
    AUDIT_SUBJECT = "Keycloak group sync"

    def self.run
      new.run
    end

    def initialize
      @client =
        Client.new(
          base_url: SiteSetting.keycloak_group_sync_base_url,
          realm: SiteSetting.keycloak_group_sync_realm,
          client_id: SiteSetting.keycloak_group_sync_client_id,
          client_secret: SiteSetting.keycloak_group_sync_client_secret,
        )
      @member_cache = {} # keycloak group name => [game uids] (shared between mappings)
    end

    def run
      mappings = parse_mappings
      if mappings.empty?
        log "no mappings configured"
        return
      end

      tree = @client.groups
      by_name = index_groups(tree)

      mappings.each do |discourse_name, kc_names|
        begin
          sync_one(discourse_name, kc_names, by_name)
        rescue => e
          # Would be very skill issue if a typo caused a bunch of removals :godo:
          where = (e.backtrace || []).reject { |l| l.include?("/gems/") }.first(6).join(" | ")
          log "ERROR #{discourse_name}: #{e.class}: #{e.message}; group left untouched [#{where}]", :error
        end
      end
    end

    private

    # "kc-group:discourse_group" entries -> { "discourse_group" => ["kc-group", ...] }
    def parse_mappings
      SiteSetting
        .keycloak_group_sync_mappings
        .split("|")
        .map(&:strip)
        .reject(&:blank?)
        .each_with_object(Hash.new { |h, k| h[k] = [] }) do |entry, acc|
          kc, _, dc = entry.rpartition(":")
          if kc.blank? || dc.blank?
            log "ignoring malformed mapping '#{entry}' (expected keycloak-group:discourse_group)", :warn
            next
          end
          acc[dc.strip] << kc.strip
        end
    end

    def index_groups(nodes, acc = {})
      nodes.each do |g|
        acc[g["name"]] ||= g
        index_groups(g["subGroups"], acc) if g["subGroups"].present?
      end
      acc
    end

    def sync_one(discourse_name, kc_names, by_name)
      group = Group.find_by(name: discourse_name)
      raise Error, "Discourse group not found" if group.nil?
      raise Error, "automatic groups cannot be synced" if group.automatic

      uids = []
      kc_names.each do |kc_name|
        kc = by_name[kc_name]
        raise Error, "Keycloak group '#{kc_name}' not found" if kc.nil?
        uids.concat(member_uids(kc_name, kc["id"]))
      end
      uids.uniq!

      wanted_ids =
        UserAssociatedAccount
          .where(provider_name: SiteSetting.keycloak_group_sync_provider_name, provider_uid: uids)
          .pluck(:user_id)
          .uniq
      wanted = User.real.where(id: wanted_ids).to_a
      current = group.users.to_a

      to_add = wanted - current
      to_remove = current - wanted

      missing = uids.size - wanted_ids.size
      log "#{discourse_name}: keycloak=#{uids.size} matched=#{wanted_ids.size} (#{missing} without a forum account) add=#{to_add.size} remove=#{to_remove.size}"

      if wanted.empty? && current.any? && !SiteSetting.keycloak_group_sync_allow_empty
        raise Error, "would remove all #{current.size} members; enable keycloak_group_sync_allow_empty to permit"
      end

      to_add.each do |u|
        log "adding #{u.username} to #{discourse_name}"
        group.add(u)
        audit(group, u, :add)
      end
      to_remove.each do |u|
        log "removing #{u.username} from #{discourse_name}"
        group.remove(u)
        audit(group, u, :remove)
      end
    end

    def audit(group, user, action)
      group_logger = GroupActionLogger.new(Discourse.system_user, group)
      if action == :add
        group_logger.log_add_user_to_group(user, AUDIT_SUBJECT)
      else
        group_logger.log_remove_user_from_group(user, AUDIT_SUBJECT)
      end

      StaffActionLogger.new(Discourse.system_user).log_custom(
        "keycloak_group_sync_#{action}",
        { group: group.name, user: user.username, source: AUDIT_SUBJECT },
      )
    rescue => e
      log "audit log failed for #{user.username} in #{group.name}: #{e.class}: #{e.message}", :warn
    end

    def member_uids(kc_name, kc_id)
      @member_cache[kc_name] ||=
        @client
          .group_members(kc_id)
          .filter_map do |user|
            # Disabled Keycloak accounts are treated as not being members at all.
            next if user["enabled"] == false

            link =
              @client
                .federated_identities(user["id"])
                .find { |i| i["identityProvider"] == SiteSetting.keycloak_group_sync_idp_alias }
            link && link["userId"]
          end
    end

    def log(msg, level = :info)
      Rails.logger.public_send(level, "#{LOG} #{msg}")
    end
  end
end
