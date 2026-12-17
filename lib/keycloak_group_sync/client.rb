# frozen_string_literal: true

require "net/http"
require "json"
require "uri"

module ::KeycloakGroupSync
  class Error < StandardError
  end

  # Bare minimum needed to talk with keycloak hopefully
  class Client
    PAGE = 100

    def initialize(base_url:, realm:, client_id:, client_secret:)
      @base = base_url.to_s.chomp("/")
      @realm = realm
      @client_id = client_id
      @client_secret = client_secret
    end

    # Returns the group tree
    def groups
      paged("/admin/realms/#{@realm}/groups", "briefRepresentation" => "false")
    end

    # Members of a group id. Full representation so the `enabled` flag is always present.
    def group_members(group_id)
      paged("/admin/realms/#{@realm}/groups/#{group_id}/members", "briefRepresentation" => "false")
    end

    # [{"identityProvider"=>"Ss14-auth","userId"=>"...","userName"=>"..."}]
    # (with any luck, I haven't actually tested this yet :p)
    def federated_identities(user_id)
      get_json("/admin/realms/#{@realm}/users/#{user_id}/federated-identity")
    end

    private

    def token
      @token ||=
        begin
          uri = URI("#{@base}/realms/#{@realm}/protocol/openid-connect/token")
          req = Net::HTTP::Post.new(uri)
          req.set_form_data(
            "grant_type" => "client_credentials",
            "client_id" => @client_id,
            "client_secret" => @client_secret,
          )
          body = request(uri, req)
          JSON.parse(body).fetch("access_token")
        end
    end

    def paged(path, params = {})
      results = []
      first = 0
      loop do
        page = get_json(path, params.merge("first" => first, "max" => PAGE))
        results.concat(page)
        break if page.size < PAGE
        first += PAGE
      end
      results
    end

    def get_json(path, params = {})
      uri = URI("#{@base}#{path}")
      uri.query = URI.encode_www_form(params) unless params.empty?
      req = Net::HTTP::Get.new(uri)
      req["Authorization"] = "Bearer #{token}"
      req["Accept"] = "application/json"
      JSON.parse(request(uri, req))
    end

    def request(uri, req)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = 10
      http.read_timeout = 30
      res = http.request(req)
      unless res.is_a?(Net::HTTPSuccess)
        raise Error, "Keycloak #{req.method} #{uri.path} -> #{res.code}"
      end
      res.body
    end
  end
end
