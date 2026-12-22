# Rewritten from github/codeql ruby/ql/test/query-tests/security/cwe-327/weak_hashing.rb:10 (MIT).
require "digest/md5"

# Makes the stored form of a password.
class PasswordKeep
  def stored(password : String) : String
    Digest::MD5.hexdigest(password)
  end
end
