require "rails_helper"

RSpec.describe OidcClient do
  let(:key) { OpenSSL::PKey::RSA.generate(2048) }
  let(:jwk) { JWT::JWK.new(key, { kid: "test-key" }) }

  before do
    described_class.reset_cache!
    allow(described_class).to receive(:client_id).and_return("etl_client")
    allow(described_class).to receive(:client_secret).and_return("etl_secret")
    allow(described_class).to receive(:jwks).and_return({ "keys" => [ jwk.export ] })
  end

  after { described_class.reset_cache! }

  def id_token(overrides = {}, signing_key: key)
    claims = { "iss" => described_class.issuer, "aud" => "etl_client", "sub" => "42",
               "email" => "pat@example.com", "nonce" => "nonce-1",
               "iat" => Time.now.to_i, "exp" => 5.minutes.from_now.to_i }.merge(overrides)
    JWT.encode(claims, signing_key, "RS256", { kid: "test-key" })
  end

  describe ".authorize_url" do
    it "asks for a code with an S256 PKCE challenge of the verifier" do
      # Arrange
      verifier = described_class.generate_pkce_verifier

      # Act
      url = described_class.authorize_url(state: "s1", nonce: "n1", code_verifier: verifier)

      # Assert
      query = Rack::Utils.parse_query(URI(url).query)
      expect(query["code_challenge"]).to eq(described_class.pkce_challenge(verifier))
      expect(query).to include("code_challenge_method" => "S256", "state" => "s1", "nonce" => "n1",
                               "scope" => "openid email profile")
    end

    it "refuses to build a url when not configured" do
      # Arrange
      allow(described_class).to receive(:client_id).and_return("")

      # Act / Assert
      expect { described_class.authorize_url(state: "s", nonce: "n", code_verifier: "v") }
        .to raise_error(OidcClient::ConfigurationError)
    end
  end

  describe ".redirect_uri" do
    it "is APP_URL plus /auth/callback" do
      # Arrange
      allow(ENV).to receive(:fetch).and_call_original
      allow(ENV).to receive(:fetch).with("APP_URL", anything).and_return("https://etl.example.test/")

      # Act
      uri = described_class.redirect_uri

      # Assert
      expect(uri).to eq("https://etl.example.test/auth/callback")
    end
  end

  describe ".verify_id_token" do
    it "returns the claims of a token signed by the sso server's key" do
      # Act
      claims = described_class.verify_id_token(id_token)

      # Assert
      expect(claims).to include("sub" => "42", "email" => "pat@example.com")
    end

    it "rejects a token for another client" do
      # Act / Assert
      expect { described_class.verify_id_token(id_token({ "aud" => "someone_else" })) }
        .to raise_error(JWT::InvalidAudError)
    end

    it "rejects a token signed by an unknown key" do
      # Arrange
      forged = id_token({}, signing_key: OpenSSL::PKey::RSA.generate(2048))

      # Act / Assert
      expect { described_class.verify_id_token(forged) }.to raise_error(JWT::VerificationError)
    end
  end

  describe ".exchange_and_verify" do
    it "posts the code with the PKCE verifier and returns verified claims" do
      # Arrange
      token_response = instance_double(Net::HTTPOK, code: "200", body: { id_token: id_token }.to_json)
      allow(Net::HTTP).to receive(:post_form).and_return(token_response)

      # Act
      claims = described_class.exchange_and_verify(code: "abc", code_verifier: "verifier-1",
                                                   expected_nonce: "nonce-1")

      # Assert
      expect(claims["sub"]).to eq("42")
      expect(Net::HTTP).to have_received(:post_form)
        .with(URI("#{described_class.issuer}/token"),
              hash_including("code" => "abc", "code_verifier" => "verifier-1",
                             "grant_type" => "authorization_code", "client_id" => "etl_client"))
    end

    it "rejects a token whose nonce doesn't match the sign-in" do
      # Arrange
      allow(described_class).to receive(:exchange_code).and_return({ "id_token" => id_token })

      # Act / Assert
      expect do
        described_class.exchange_and_verify(code: "abc", code_verifier: "v", expected_nonce: "other")
      end.to raise_error(/nonce mismatch/)
    end

    it "raises when the sso server refuses the code" do
      # Arrange
      refused = instance_double(Net::HTTPBadRequest, code: "400", body: '{"error":"invalid_grant"}')
      allow(Net::HTTP).to receive(:post_form).and_return(refused)

      # Act / Assert
      expect do
        described_class.exchange_and_verify(code: "bad", code_verifier: "v", expected_nonce: "nonce-1")
      end.to raise_error(/Token exchange failed \(400\)/)
    end
  end
end
