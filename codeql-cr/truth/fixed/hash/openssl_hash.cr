# Written for this set.
require "crypto/bcrypt/password"

# Makes the stored form of a password.
class PasswordBlock
  def stored(password : String) : String
    Crypto::Bcrypt::Password.create(password).to_s
  end
end
