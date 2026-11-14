module SsoHelpers
  # Signs in through the real sso endpoints, with the sso server's token
  # exchange stubbed out, and returns the browser session cookie
  # ("_etl_browser_uid=...") ready to send back in a Cookie header.
  # The cookie is scoped to ".cnxkit.com", so Rack::Test's jar won't replay
  # it on the test host; specs pass it explicitly instead.
  def browser_cookie_for(user, claims: nil)
    allow(OidcClient).to receive(:configured?).and_return(true)
    allow(OidcClient).to receive(:exchange_and_verify)
      .and_return(claims || { "sub" => user.sso_sub || "sso-#{user.id}", "email" => user.email })
    get "/auth/sso"
    state = Rack::Utils.parse_query(URI(response.location).query)["state"]
    get "/auth/callback", params: { code: "test", state: state }
    browser_cookie_from(response)
  end

  def browser_cookie_from(response)
    Array(response.headers["Set-Cookie"]).join("\n")[/_etl_browser_uid=[^;\s]+/]
  end
end

RSpec.configure do |config|
  config.include SsoHelpers, type: :request
end
