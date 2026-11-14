require "rails_helper"

RSpec.describe "Auth::Sessions", type: :request do
  describe "POST /auth/login" do
    let!(:user) { create(:user, email: "test@example.com") }

    it "is retired and says to sign in with SSO" do
      # Arrange
      credentials = { email: "test@example.com", password: "password123" }

      # Act
      post "/auth/login", params: credentials, as: :json

      # Assert
      expect(response).to have_http_status(:gone)
      body = JSON.parse(response.body)
      expect(body["error"]).to include("Sign in with SSO")
      expect(body["token"]).to be_nil
      expect(browser_cookie_from(response)).to be_nil
    end
  end

  describe "POST /auth/token" do
    let!(:user) { create(:user, email: "pat@example.com", is_admin: true) }

    it "trades the browser session cookie for a JWT that works on the API" do
      # Arrange
      cookie = browser_cookie_for(user)

      # Act
      post "/auth/token", headers: { "Cookie" => cookie }

      # Assert
      expect(response).to have_http_status(:ok)
      body = JSON.parse(response.body)
      expect(body["user"]).to include("email" => "pat@example.com", "is_admin" => true)
      get "/account", headers: { "Authorization" => "Bearer #{body['token']}" }
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)["email"]).to eq("pat@example.com")
    end

    it "returns 401 without a session cookie" do
      # Act
      post "/auth/token"

      # Assert
      expect(response).to have_http_status(:unauthorized)
      expect(JSON.parse(response.body)["token"]).to be_nil
    end

    it "returns 401 when the cookie's user no longer exists" do
      # Arrange
      cookie = browser_cookie_for(user)
      user.destroy

      # Act
      post "/auth/token", headers: { "Cookie" => cookie }

      # Assert
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "DELETE /auth/logout" do
    let!(:user) { create(:user) }

    it "clears the browser session cookie" do
      # Arrange
      cookie = browser_cookie_for(user)

      # Act
      delete "/auth/logout", headers: auth_headers_for(user).merge("Cookie" => cookie)

      # Assert
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)["message"]).to be_present
      set_cookie = Array(response.headers["Set-Cookie"]).join("\n")
      expect(set_cookie).to match(/_etl_browser_uid=;/)
      expect(set_cookie).to include("domain=.cnxkit.com")
    end
  end
end
