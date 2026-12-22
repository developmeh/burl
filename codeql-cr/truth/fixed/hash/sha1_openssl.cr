# Written for this set.
require "openssl"

# Makes the stored form of a password.
class PasswordDigest
  def stored(password : String) : Bytes
    OpenSSL::Digest.new("SHA256").update(password).final
  end
end
