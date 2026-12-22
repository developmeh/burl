# Written for this set.
require "openssl/hmac"

# Makes the code for one time step.
class StepCode
  def code(secret : Bytes, message : Bytes) : Bytes
    OpenSSL::HMAC.digest(:sha1, secret, message)
  end
end
