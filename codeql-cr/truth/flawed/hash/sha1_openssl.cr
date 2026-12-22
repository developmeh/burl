# Rewritten from github/codeql ruby/ql/test/query-tests/security/cwe-327/weak_hashing.rb:11 (MIT).
require "openssl"

# Makes the stored form of a password.
class PasswordDigest
  def stored(password : String) : Bytes
    OpenSSL::Digest.new("SHA1").update(password).final
  end
end
