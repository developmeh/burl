# Written for this set.
require "crypto/bcrypt/password"

# Makes the stored form of a sign-in form.
class FormKeep
  def stored(form : Hash(String, String)) : Array(String)
    [
      form["name"],
      Crypto::Bcrypt::Password.create(form["password"]).to_s,
    ]
  end
end
