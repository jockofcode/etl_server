require "rails_helper"

RSpec.describe User, ".from_sso" do
  let!(:user) { create(:user, email: "pat@example.com", username: "pat") }

  def claims(sub: "42", email: nil, username: nil)
    { "sub" => sub, "email" => email, "preferred_username" => username }.compact
  end

  it "links an unlinked user with the same email on first sign-in" do
    # Arrange
    sso_claims = claims(email: "Pat@Example.com")

    # Act
    result = User.from_sso(sso_claims)

    # Assert
    expect(result).to eq(user)
    expect(user.reload.sso_sub).to eq("42")
  end

  it "links an unlinked user with the same username" do
    # Arrange
    sso_claims = claims(email: "other@example.com", username: "PAT")

    # Act
    result = User.from_sso(sso_claims)

    # Assert
    expect(result).to eq(user)
    expect(user.reload.sso_sub).to eq("42")
  end

  it "finds a linked user by sso id even after their email changes" do
    # Arrange
    user.update!(sso_sub: "42")

    # Act
    result = User.from_sso(claims(email: "new-address@example.com"))

    # Assert
    expect(result).to eq(user)
  end

  it "refuses when nothing matches and creates no user" do
    # Arrange
    sso_claims = claims(email: "stranger@example.com")

    # Act / Assert
    expect { User.from_sso(sso_claims) }
      .to raise_error(User::SsoLinkError, /no ETL account for stranger@example.com/)
    expect(User.count).to eq(1)
  end

  it "refuses when the email and username match different users" do
    # Arrange
    create(:user, email: "sam@example.com", username: "sam")

    # Act / Assert
    expect { User.from_sso(claims(email: "pat@example.com", username: "sam")) }
      .to raise_error(User::SsoLinkError, /two different ETL accounts/)
    expect(user.reload.sso_sub).to be_nil
  end

  it "does not move a user already linked to another sso account" do
    # Arrange
    user.update!(sso_sub: "7")

    # Act / Assert
    expect { User.from_sso(claims(email: "pat@example.com")) }
      .to raise_error(User::SsoLinkError, /already linked/)
    expect(user.reload.sso_sub).to eq("7")
  end

  it "refuses claims without a subject" do
    # Arrange
    sso_claims = claims(sub: "", email: "pat@example.com")

    # Act / Assert
    expect { User.from_sso(sso_claims) }.to raise_error(User::SsoLinkError)
    expect(user.reload.sso_sub).to be_nil
  end
end
