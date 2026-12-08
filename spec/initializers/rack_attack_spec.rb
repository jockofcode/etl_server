require "rails_helper"

RSpec.describe "Rack::Attack sso sign-in throttles" do
  def discriminator(name, path, method: "GET")
    # Arrange
    env = Rack::MockRequest.env_for(path, method: method, "REMOTE_ADDR" => "203.0.113.9")
    request = Rack::Attack::Request.new(env)
    # Act
    Rack::Attack.throttles.fetch(name).block.call(request)
  end

  %w[sso-sign-in/ip sso-sign-in/ip/sustained].each do |name|
    describe name do
      it "counts requests to /auth/sso and /auth/callback by IP" do
        # Assert
        expect(discriminator(name, "/auth/sso")).to eq("203.0.113.9")
        expect(discriminator(name, "/auth/callback?code=x&state=y")).to eq("203.0.113.9")
      end

      it "ignores other paths" do
        # Assert
        expect(discriminator(name, "/login")).to be_nil
        expect(discriminator(name, "/auth/token", method: "POST")).to be_nil
        expect(discriminator(name, "/")).to be_nil
      end
    end
  end

  it "answers throttled requests with a 429" do
    # Act
    status, = Rack::Attack.throttled_responder.call({})
    # Assert
    expect(status).to eq(429)
  end
end
