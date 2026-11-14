require "net/http"
require "json"
require "uri"
require "jwt"
require "securerandom"
require "digest"
require "base64"

# Minimal OpenID Connect Relying Party client for the sso server
# (https://sso.cnxkit.com). Implements the authorization code flow with PKCE
# and ID token verification against the provider's published JWKS.
module OidcClient
  class ConfigurationError < StandardError; end

  JWKS_CACHE_TTL = 300 # seconds

  # "profile" lets sso send preferred_username once it has usernames.
  SCOPE = "openid email profile".freeze

  def self.issuer
    ENV.fetch("SSO_ISSUER", "https://sso.cnxkit.com")
  end

  def self.client_id
    ENV.fetch("SSO_CLIENT_ID", "")
  end

  def self.client_secret
    ENV.fetch("SSO_CLIENT_SECRET", "")
  end

  def self.configured?
    !client_id.empty? && !client_secret.empty?
  end

  # Where the browser-facing ETL app lives; sso sends the browser back here.
  def self.app_url
    ENV.fetch("APP_URL", "https://etl.cnxkit.com").chomp("/")
  end

  def self.redirect_uri
    "#{app_url}/auth/callback"
  end

  def self.generate_pkce_verifier
    SecureRandom.urlsafe_base64(48)
  end

  def self.pkce_challenge(verifier)
    Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false)
  end

  def self.authorize_url(state:, nonce:, code_verifier:)
    raise ConfigurationError, "SSO_CLIENT_ID/SSO_CLIENT_SECRET are not set" unless configured?

    params = {
      response_type: "code",
      client_id: client_id,
      redirect_uri: redirect_uri,
      scope: SCOPE,
      state: state,
      nonce: nonce,
      code_challenge: pkce_challenge(code_verifier),
      code_challenge_method: "S256"
    }
    "#{issuer}/authorize?#{URI.encode_www_form(params)}"
  end

  # Exchanges an authorization code for tokens, verifies the ID token's
  # signature and claims, and returns the decoded claims (sub, email, ...).
  def self.exchange_and_verify(code:, code_verifier:, expected_nonce:)
    tokens = exchange_code(code: code, code_verifier: code_verifier)
    claims = verify_id_token(tokens.fetch("id_token"))

    raise "ID token nonce mismatch (possible replay)" if claims["nonce"] != expected_nonce

    claims
  end

  def self.exchange_code(code:, code_verifier:)
    response = Net::HTTP.post_form(URI("#{issuer}/token"), {
      "grant_type" => "authorization_code",
      "code" => code,
      "redirect_uri" => redirect_uri,
      "client_id" => client_id,
      "client_secret" => client_secret,
      "code_verifier" => code_verifier
    })

    raise "Token exchange failed (#{response.code}): #{response.body}" unless response.code == "200"

    JSON.parse(response.body)
  end

  def self.verify_id_token(id_token)
    claims, _header = JWT.decode(
      id_token, nil, true,
      algorithms: [ "RS256" ], jwks: JWT::JWK::Set.new(jwks),
      iss: issuer, verify_iss: true,
      aud: client_id, verify_aud: true
    )
    claims
  end

  def self.jwks
    @jwks = nil if @jwks_expires_at && Time.now > @jwks_expires_at
    @jwks ||= begin
      response = Net::HTTP.get_response(URI("#{issuer}/.well-known/jwks.json"))
      raise "Failed to fetch JWKS (#{response.code})" unless response.code == "200"
      @jwks_expires_at = Time.now + JWKS_CACHE_TTL
      JSON.parse(response.body)
    end
  end

  def self.reset_cache!
    @jwks = nil
    @jwks_expires_at = nil
  end
end
