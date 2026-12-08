class Rack::Attack
  # Use the real client IP when behind an Nginx reverse proxy.
  class Request < ::Rack::Request
    def remote_ip
      @remote_ip ||= (env["action_dispatch.remote_ip"] || ip).to_s
    end
  end

  # Sign-in goes through sso: /auth/sso starts it and /auth/callback finishes
  # it (each callback makes a request to the sso server). A normal sign-in
  # hits both, so these limits leave room for a few retries.
  SSO_SIGN_IN_PATHS = %w[/auth/sso /auth/callback].freeze

  throttle("sso-sign-in/ip", limit: 10, period: 20.seconds) do |req|
    req.remote_ip if SSO_SIGN_IN_PATHS.include?(req.path)
  end

  throttle("sso-sign-in/ip/sustained", limit: 30, period: 5.minutes) do |req|
    req.remote_ip if SSO_SIGN_IN_PATHS.include?(req.path)
  end

  self.throttled_responder = lambda do |env|
    [
      429,
      { "Content-Type" => "text/html; charset=utf-8" },
      ["<html><body><h1>Too many sign-in attempts. Please wait a minute and try again.</h1></body></html>"]
    ]
  end
end
