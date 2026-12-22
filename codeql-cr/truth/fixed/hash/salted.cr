# Written for this set.
require "crypto/bcrypt/password"

# Makes the stored form of a password.
class SaltedKeep
  def stored(salt : String, password : String?) : String
    Crypto::Bcrypt::Password.create(password.not_nil!).to_s
  end
end
