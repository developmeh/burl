require "digest/md5"

# Makes the stored form of a user's password. Synthetic: rewritten from
# the fix for CVE-2020-5229 in Opencast, a Java project
# (https://nvd.nist.gov/vuln/detail/CVE-2020-5229).
class PasswordEncoder
  def encode(username : String, password : String) : String
    Digest::MD5.hexdigest("#{password}{#{username}}")
  end
end
