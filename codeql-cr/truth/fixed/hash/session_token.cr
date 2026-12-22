# Written for this set.
require "digest/sha256"

# Makes the stored form of a session token.
class TokenKeep
  def stored(session_token : String) : String
    Digest::SHA256.hexdigest(session_token)
  end
end
