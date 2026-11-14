require "rails_helper"

RSpec.describe "Admin::Users", type: :request do
  let!(:admin) { create(:user, email: "admin@example.com", is_admin: true) }

  describe "POST /admin/users" do
    it "creates a passwordless user who links on first sso sign-in" do
      # Arrange
      payload = { user: { email: "new@example.com", username: "newbie", password: "ignored123" } }

      # Act
      post "/admin/users", params: payload, headers: auth_headers_for(admin), as: :json

      # Assert
      expect(response).to have_http_status(:created)
      body = JSON.parse(response.body)
      expect(body).to include("email" => "new@example.com", "username" => "newbie", "sso_linked" => false)
      created = User.find_by!(email: "new@example.com")
      expect(created.password_digest).to be_nil
      expect(created.sso_sub).to be_nil
    end

    it "is forbidden to non-admins" do
      # Arrange
      member = create(:user, email: "member@example.com")

      # Act
      post "/admin/users", params: { user: { email: "x@example.com" } },
                           headers: auth_headers_for(member), as: :json

      # Assert
      expect(response).to have_http_status(:forbidden)
      expect(User.find_by(email: "x@example.com")).to be_nil
    end
  end

  describe "GET /admin/users" do
    it "shows whether each user is linked to sso" do
      # Arrange
      create(:user, email: "linked@example.com", sso_sub: "sub-9")

      # Act
      get "/admin/users", headers: auth_headers_for(admin)

      # Assert
      expect(response).to have_http_status(:ok)
      by_email = JSON.parse(response.body).index_by { |u| u["email"] }
      expect(by_email["linked@example.com"]["sso_linked"]).to be true
      expect(by_email["admin@example.com"]["sso_linked"]).to be false
    end
  end

  describe "PATCH /admin/users/:id" do
    it "updates details but never sets a password" do
      # Arrange
      member = create(:user, email: "member@example.com")

      # Act
      patch "/admin/users/#{member.id}", params: { user: { username: "member", password: "newpass123" } },
                                         headers: auth_headers_for(admin), as: :json

      # Assert
      expect(response).to have_http_status(:ok)
      expect(member.reload.username).to eq("member")
      expect(member.password_digest).to be_nil
    end
  end
end
