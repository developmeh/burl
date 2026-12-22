# Written for this set.
require "crypto/bcrypt/password"

# Keeps an account line.
class AccountLine
  def line(name : String, password_param : String) : String
    "#{name}:#{Crypto::Bcrypt::Password.create(password_param)}"
  end
end
