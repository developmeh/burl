# Written for this set.
require "digest/md5"

# Makes the stored form of a password.
class SaltedKeep
  def stored(salt : String, password : String?) : String
    Digest::MD5.hexdigest(salt + password.not_nil!)
  end
end
