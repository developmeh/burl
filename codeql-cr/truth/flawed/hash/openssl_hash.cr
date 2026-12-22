# Written for this set.
require "openssl"

# Makes the stored form of a password.
class PasswordBlock
  def stored(password : String) : String
    OpenSSL::MD5.hash(password).to_slice.hexstring
  end
end
