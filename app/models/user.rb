class User < ApplicationRecord
  # Sign-in goes through the sso server. The password_digest column is no
  # longer used but stays in the database.
  has_many :api_tokens, dependent: :destroy
  has_many :nas_accounts, dependent: :destroy
  has_many :nas_copy_transfers, dependent: :destroy

  USERNAME_FORMAT = /\A[a-z0-9]([a-z0-9\-]*[a-z0-9])?\z/

  validates :email, presence: true, uniqueness: { case_sensitive: false },
                    format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :username,
            format: { with: USERNAME_FORMAT,
                      message: "must contain only lowercase letters, digits, and hyphens, and must not start or end with a hyphen" },
            uniqueness: { case_sensitive: false },
            allow_nil: true

  before_save { self.email = email.downcase }

  # ── SSO linking ───────────────────────────────────────────────────────────

  class SsoLinkError < StandardError; end

  # Returns the user an sso sign-in belongs to. A user already linked to this
  # sso account is found by sso_sub. Otherwise the first sign-in links the
  # unlinked user whose email or username matches the sso account.
  # Raises SsoLinkError when there is no single user to link. Never creates users.
  def self.from_sso(claims)
    sub = claims["sub"].to_s
    raise SsoLinkError, "The sign-in server didn't say who you are." if sub.empty?

    linked = find_by(sso_sub: sub)
    return linked if linked

    email    = claims["email"].to_s.strip.downcase.presence
    username = claims["preferred_username"].to_s.strip.downcase.presence
    matches  = [ email && find_by(email: email), username && find_by(username: username) ].compact.uniq

    if matches.empty?
      raise SsoLinkError, "There is no ETL account for #{email || username || 'this sign-in'}. Ask an admin to add you."
    end
    if matches.size > 1
      raise SsoLinkError, "Your email and username belong to two different ETL accounts. Ask an admin to sort it out."
    end

    user = matches.first
    # Only link a user who isn't linked yet; the conditional update also
    # stops two sso accounts racing to claim the same user.
    unless where(id: user.id, sso_sub: nil).update_all(sso_sub: sub, updated_at: Time.current) == 1
      raise SsoLinkError, "That ETL account is already linked to a different sign-in. Ask an admin to sort it out."
    end

    Rails.logger.info("[SSO] Linked user #{user.id} to sso account #{sub}")
    user.reload
  end

  # ── SMB credentials (stored encrypted) ────────────────────────────────────

  attr_writer :smb_password

  def smb_password
    return @smb_password if @smb_password
    return nil if smb_password_ciphertext.blank?
    smb_encryptor.decrypt_and_verify(smb_password_ciphertext)
  rescue ActiveSupport::MessageVerifier::InvalidSignature,
         ActiveSupport::MessageEncryptor::InvalidMessage
    nil
  end

  def smb_connected?
    smb_username.present? && smb_password_ciphertext.present?
  end

  before_save :encrypt_smb_password

  private

  def encrypt_smb_password
    return unless @smb_password
    self.smb_password_ciphertext = @smb_password.present? ? smb_encryptor.encrypt_and_sign(@smb_password) : nil
  end

  def smb_encryptor
    key = ActiveSupport::KeyGenerator.new(
      Rails.application.secret_key_base, iterations: 1000
    ).generate_key("etl_smb_credentials", 32)
    ActiveSupport::MessageEncryptor.new(key)
  end
end
