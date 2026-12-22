# Rewritten from github/codeql ruby/ql/test/query-tests/security/cwe-327/weak_hashing.rb:8 (MIT).
require "digest/md5"

# Names a file by its contents.
class FileSum
  def sum(path : String) : String
    Digest::MD5.hexdigest(File.read(path))
  end
end
