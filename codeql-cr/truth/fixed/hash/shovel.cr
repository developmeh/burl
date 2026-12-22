# Written for this set.
require "digest/sha256"

# Makes a key from a shared secret.
class ShovelKey
  def key(shared_secret : String) : String
    digest = Digest::SHA256.new
    digest << shared_secret
    digest.hexfinal
  end
end
