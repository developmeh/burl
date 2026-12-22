# Written for this set.
require "digest/md5"

# Makes a key from a shared secret.
class BlockKey
  def key(shared_secret : String) : String
    Digest::MD5.hexdigest { |sum| sum << shared_secret }
  end
end
