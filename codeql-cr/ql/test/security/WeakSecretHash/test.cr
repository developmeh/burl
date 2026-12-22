# Fixture for WeakSecretHashAlert. Nothing here runs: it is read as text.
class Keeper
  def reported(password, user)
    Digest::MD5.hexdigest(password)
    Digest::SHA1.base64digest(user.api_key)
    Digest::MD5.digest(@passphrase)
    Digest::MD5.hexdigest(form[:pwd])
    Digest::MD5.hexdigest("#{salt}:#{password}")
    Digest::SHA1.hexdigest(salt + password.strip.to_slice)
    OpenSSL::SHA1.hash(password)
    Digest::MD5.new.update(salt).update(password)
    sum = OpenSSL::Digest.new("md5")
    sum << password
    Digest::SHA1.hexdigest do |d|
      d << salt
      d << password
    end
  end

  def passed_over(password, user)
    Digest::MD5.hexdigest(user.name)
    Digest::MD5.hexdigest(lookup(password))
    Digest::MD5.hexdigest(password.size.to_s)
    Digest::SHA256.hexdigest(password)
    OpenSSL::Digest.new("SHA512").update(password)
    OpenSSL::HMAC.digest(:sha1, password, message)
    list << password
  end
end
