# Rewritten from github/codeql ruby/ql/test/query-tests/security/cwe-327/weak_hashing.rb:13 (MIT).
require "digest/sha1"

# Makes a key from a shared secret.
class SharedKey
  def key(secret : String) : String
    text = secret
    Digest::SHA1.hexdigest(text)
  end
end
