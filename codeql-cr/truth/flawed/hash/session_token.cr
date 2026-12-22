# Written for this set.
require "digest/sha1"

# Makes the stored form of a session token.
class TokenKeep
  def stored(session_token : String) : String
    Digest::SHA1.hexdigest(session_token)
  end
end
