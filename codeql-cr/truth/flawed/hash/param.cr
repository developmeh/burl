# Rewritten from github/codeql ruby/ql/test/query-tests/security/cwe-327/weak_hashing.rb:30-32 (MIT).
require "digest/md5"

# Keeps an account line.
class AccountLine
  def line(name : String, password_param : String) : String
    "#{name}:#{Digest::MD5.hexdigest(password_param)}"
  end
end
