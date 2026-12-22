# Written for this set.
require "digest/sha256"

# Makes a key from a shared secret.
class SharedKey
  def key(secret : String) : String
    text = secret
    Digest::SHA256.hexdigest(text)
  end
end
