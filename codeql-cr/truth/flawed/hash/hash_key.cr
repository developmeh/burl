# Rewritten from github/codeql ruby/ql/test/query-tests/security/cwe-327/weak_hashing.rb:27-28 (MIT).
require "digest/md5"

# Makes the stored form of a sign-in form.
class FormKeep
  def stored(form : Hash(String, String)) : Array(String)
    [
      Digest::MD5.hexdigest(form["name"]),
      Digest::MD5.hexdigest(form["password"]),
    ]
  end
end
