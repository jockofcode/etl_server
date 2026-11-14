require "rails_helper"

RSpec.describe "Sign in with SSO", type: :request do
  let!(:user) { create(:user, email: "pat@example.com", username: "pat") }

  before do
    allow(OidcClient).to receive(:configured?).and_return(true)
    allow(OidcClient).to receive(:client_id).and_return("client_test")
  end

  # Starts the flow and returns the state the callback must echo back.
  def start_sso(params = {})
    get "/auth/sso", params: params
    Rack::Utils.parse_query(URI(response.location).query)["state"]
  end

  def finish_sso(claims, state: start_sso)
    allow(OidcClient).to receive(:exchange_and_verify).and_return(claims)
    get "/auth/callback", params: { code: "abc", state: state }
  end

  describe "GET /auth/sso" do
    it "explains when sso isn't configured instead of crashing" do
      # Arrange
      allow(OidcClient).to receive(:configured?).and_return(false)

      # Act
      get "/auth/sso"

      # Assert
      expect(response).to have_http_status(:service_unavailable)
      expect(response.body).to include("set up on this server")
      expect(response.body).to include('href="/auth/sso"')
    end

    it "sends the browser to the sso server with PKCE, state and nonce" do
      # Act
      get "/auth/sso"

      # Assert
      expect(response).to have_http_status(:found)
      expect(response.location).to start_with("#{OidcClient.issuer}/authorize?")
      query = Rack::Utils.parse_query(URI(response.location).query)
      expect(query).to include("response_type" => "code", "client_id" => "client_test",
                               "scope" => "openid email profile", "code_challenge_method" => "S256",
                               "redirect_uri" => "#{OidcClient.app_url}/auth/callback")
      expect(query["state"]).to be_present
      expect(query["nonce"]).to be_present
      expect(query["code_challenge"]).to be_present
    end

    it "restarts on APP_URL's host when the browser is on another host" do
      # Arrange
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("APP_URL").and_return("https://etl.cnxkit.com")
      allow(OidcClient).to receive(:app_url).and_return("https://etl.cnxkit.com")

      # Act
      get "/auth/sso", params: { redirect: "https://pat.etl.cnxkit.com/report" }, headers: { "Host" => "cnxkit.com" }

      # Assert
      expect(response).to redirect_to(
        "https://etl.cnxkit.com/auth/sso?redirect=https%3A%2F%2Fpat.etl.cnxkit.com%2Freport"
      )
    end
  end

  describe "GET /auth/callback" do
    it "links the matching user, sets the browser cookie and returns to the flow editor" do
      # Act
      finish_sso({ "sub" => "42", "email" => "pat@example.com" })

      # Assert
      expect(response).to redirect_to("/#/login")
      expect(user.reload.sso_sub).to eq("42")
      set_cookie = Array(response.headers["Set-Cookie"]).join("\n")
      expect(set_cookie).to include("domain=.cnxkit.com")
      expect(set_cookie).to match(/httponly/i)
      expect(browser_cookie_from(response)).to be_present
    end

    it "returns to a flow subdomain passed as redirect" do
      # Arrange
      state = start_sso(redirect: "https://pat.etl.cnxkit.com/report.html")

      # Act
      finish_sso({ "sub" => "42", "email" => "pat@example.com" }, state: state)

      # Assert
      expect(response).to redirect_to("https://pat.etl.cnxkit.com/report.html")
    end

    it "ignores a redirect to another site" do
      # Arrange
      state = start_sso(redirect: "https://evil.example.com/")

      # Act
      finish_sso({ "sub" => "42", "email" => "pat@example.com" }, state: state)

      # Assert
      expect(response).to redirect_to("/#/login")
    end

    it "refuses an sso account with no matching user and creates none" do
      # Act
      finish_sso({ "sub" => "99", "email" => "stranger@example.com" })

      # Assert
      expect(response).to have_http_status(:forbidden)
      expect(response.body).to include("no ETL account for stranger@example.com")
      expect(User.where(email: "stranger@example.com")).to be_empty
      expect(browser_cookie_from(response)).to be_nil
    end

    it "rejects a callback whose state doesn't match" do
      # Arrange
      start_sso

      # Act
      finish_sso({ "sub" => "42", "email" => "pat@example.com" }, state: "forged")

      # Assert
      expect(response).to have_http_status(:unauthorized)
      expect(response.body).to include("sign-in expired")
      expect(user.reload.sso_sub).to be_nil
    end

    it "rejects a callback without a sign-in in progress" do
      # Arrange
      allow(OidcClient).to receive(:exchange_and_verify)

      # Act
      get "/auth/callback", params: { code: "abc", state: "anything" }

      # Assert
      expect(response).to have_http_status(:unauthorized)
      expect(OidcClient).not_to have_received(:exchange_and_verify)
    end

    it "shows a message when the user cancels at the sso server" do
      # Arrange
      state = start_sso
      allow(OidcClient).to receive(:exchange_and_verify)

      # Act
      get "/auth/callback", params: { error: "access_denied", state: state }

      # Assert
      expect(response).to have_http_status(:unauthorized)
      expect(response.body).to include("cancelled or refused")
      expect(OidcClient).not_to have_received(:exchange_and_verify)
    end

    it "shows an error when the token exchange fails" do
      # Arrange
      state = start_sso
      allow(OidcClient).to receive(:exchange_and_verify).and_raise("Token exchange failed (400)")

      # Act
      get "/auth/callback", params: { code: "abc", state: state }

      # Assert
      expect(response).to have_http_status(:unauthorized)
      expect(response.body).to include("Sign-in failed")
      expect(browser_cookie_from(response)).to be_nil
    end
  end
end
