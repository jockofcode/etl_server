require "cgi"

module Auth
  # Browser sign-in goes through the sso server (OpenID Connect). A finished
  # sign-in sets the signed _etl_browser_uid cookie (domain .cnxkit.com, used
  # by flow subdomains); the flow editor then trades that cookie for a
  # short-lived API JWT at POST /auth/token.
  class SessionsController < ApplicationController
    BROWSER_COOKIE = :_etl_browser_uid
    OIDC_COOKIE    = :_etl_oidc
    COOKIE_DOMAIN  = ".cnxkit.com".freeze
    FLOW_HOST      = /\A[a-z0-9]([a-z0-9\-]*[a-z0-9])?\.etl\.cnxkit\.com\z/

    # POST /auth/login — password sign-in was removed in favour of sso.
    # Answers loudly so old scripts fail with a reason instead of a bare 404.
    def create
      render json: { error: "Password sign-in has been removed. Sign in with SSO at #{OidcClient.app_url}/" },
             status: :gone
    end

    # GET /auth/sso — send the browser to the sso server to sign in
    def sso_start
      unless OidcClient.configured?
        return render_login_page(error: "Sign-in isn't set up on this server yet.", status: :service_unavailable)
      end

      # The callback lands on APP_URL, so the pending-sign-in cookie must be
      # set there too (it is host-only).
      if (canonical = canonical_start_url)
        return redirect_to canonical, allow_other_host: true
      end

      state    = SecureRandom.urlsafe_base64(32)
      nonce    = SecureRandom.urlsafe_base64(32)
      verifier = OidcClient.generate_pkce_verifier
      cookies.encrypted[OIDC_COOKIE] = {
        value:     { "state" => state, "nonce" => nonce, "verifier" => verifier,
                     "return_to" => safe_return_to(params[:redirect]) },
        path:      "/",
        secure:    Rails.env.production?,
        httponly:  true,
        same_site: :lax,
        expires:   10.minutes
      }
      redirect_to OidcClient.authorize_url(state: state, nonce: nonce, code_verifier: verifier),
                  allow_other_host: true
    end

    # GET /auth/callback — the sso server sends the browser back here
    def sso_callback
      pending = cookies.encrypted[OIDC_COOKIE]
      cookies.delete(OIDC_COOKIE, path: "/")

      return render_login_page(error: "Sign-in was cancelled or refused.") if params[:error].present?
      unless pending.is_a?(Hash) && params[:state].present? &&
             ActiveSupport::SecurityUtils.secure_compare(params[:state].to_s, pending["state"].to_s)
        return render_login_page(error: "Your sign-in expired. Please try again.")
      end

      claims = OidcClient.exchange_and_verify(code: params[:code].to_s,
                                              code_verifier: pending["verifier"],
                                              expected_nonce: pending["nonce"])
      set_browser_session_cookie(User.from_sso(claims).id)
      redirect_to pending["return_to"].presence || "/#/login", allow_other_host: true
    rescue User::SsoLinkError => e
      render_login_page(error: e.message, status: :forbidden)
    rescue StandardError => e
      Rails.logger.error("[SSO] Sign-in failed: #{e.class}: #{e.message}")
      render_login_page(error: "Sign-in failed. Please try again.")
    end

    # POST /auth/token — trade the browser session cookie for an API JWT.
    # Cross-site requests don't carry the SameSite=Lax cookie, and no CORS
    # headers are sent, so other sites can't read the token.
    def token
      uid  = cookies.signed[BROWSER_COOKIE]
      user = User.find_by(id: uid) if uid.present?
      return render json: { error: "Not signed in" }, status: :unauthorized unless user

      render json: { token: JwtAuthenticatable.generate_token(user.id),
                     user: { id: user.id, email: user.email, is_admin: user.is_admin } },
             status: :ok
    end

    # DELETE /auth/logout
    def destroy
      cookies.delete(BROWSER_COOKIE, domain: COOKIE_DOMAIN, path: "/")
      render json: { message: "Logged out successfully" }, status: :ok
    end

    private

    def set_browser_session_cookie(user_id)
      cookies.signed[BROWSER_COOKIE] = {
        value:     user_id,
        domain:    COOKIE_DOMAIN,
        path:      "/",
        secure:    Rails.env.production?,
        httponly:  true,
        same_site: :lax,
        expires:   30.days
      }
    end

    # When APP_URL is set and the browser is on another host (cnxkit.com,
    # www, api), restart the sign-in on APP_URL's host.
    def canonical_start_url
      return nil if ENV["APP_URL"].blank?

      app_host = URI(OidcClient.app_url).host
      return nil if app_host.blank? || request.host == app_host

      query = params[:redirect].present? ? "?#{URI.encode_www_form(redirect: params[:redirect])}" : ""
      "#{OidcClient.app_url}/auth/sso#{query}"
    end

    # Only allow returning to this app or to a flow subdomain, so the sign-in
    # can't be used as an open redirect.
    def safe_return_to(raw)
      url = raw.to_s
      return nil if url.empty? || url.include?("\\")
      return url if url.start_with?("/") && !url.start_with?("//")

      uri = URI.parse(url)
      return nil unless uri.is_a?(URI::HTTPS) && uri.host.present?

      host = uri.host.downcase
      allowed = host == request.host || host == URI(OidcClient.app_url).host || host.match?(FLOW_HOST)
      allowed ? uri.to_s : nil
    rescue URI::InvalidURIError
      nil
    end

    def render_login_page(error:, status: :unauthorized)
      html = <<~HTML
        <!DOCTYPE html>
        <html lang="en">
        <head>
          <meta charset="UTF-8">
          <meta name="viewport" content="width=device-width, initial-scale=1.0">
          <title>ETL Flow Editor &mdash; Sign in</title>
          <link rel="icon" type="image/svg+xml" href="/favicon.svg">
          <link rel="stylesheet" href="/css/app.css">
        </head>
        <body>
          <div class="login-page">
            <div class="login-card">
              <h1 class="login-title">&#9881; ETL Flow Editor</h1>
              <p class="login-subtitle">Sign in to manage your ETL flows</p>
              <div class="alert alert-error" style="margin-bottom:1rem">#{CGI.escapeHTML(error)}</div>
              <a class="btn btn-primary btn-full" href="/auth/sso">Sign in with SSO</a>
            </div>
          </div>
        </body>
        </html>
      HTML
      render html: html.html_safe, content_type: "text/html", status: status
    end
  end
end
