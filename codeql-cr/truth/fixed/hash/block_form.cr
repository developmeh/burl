# Written for this set.
require "digest/sha256"

# Makes a key from a shared secret.
class BlockKey
  def key(shared_secret : String) : String
    Digest::SHA256.hexdigest { |sum| sum << shared_secret }
  end
end
