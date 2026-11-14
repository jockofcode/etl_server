require "rails_helper"

RSpec.describe User, type: :model do
  subject(:user) { build(:user) }

  describe "validations" do
    it "is valid with valid attributes" do
      expect(user).to be_valid
    end

    it "is invalid without an email" do
      user.email = nil
      expect(user).not_to be_valid
    end

    it "is invalid with a duplicate email (case-insensitive)" do
      create(:user, email: "dup@example.com")
      user.email = "DUP@EXAMPLE.COM"
      expect(user).not_to be_valid
    end

    it "is invalid with a malformed email" do
      user.email = "not-an-email"
      expect(user).not_to be_valid
    end

    it "saves without a password, since sign-in goes through sso" do
      # Arrange
      passwordless = build(:user, email: "nopass@example.com", username: "nopass")

      # Act
      saved = passwordless.save

      # Assert
      expect(saved).to be true
      expect(passwordless.reload.password_digest).to be_nil
    end

    it "is invalid with a duplicate sso_sub" do
      # Arrange
      create(:user, sso_sub: "sub-1")
      user.sso_sub = "sub-1"

      # Act / Assert
      expect { user.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe "email normalization" do
    it "downcases the email before saving" do
      user = create(:user, email: "UPPER@EXAMPLE.COM")
      expect(user.reload.email).to eq("upper@example.com")
    end
  end
end
