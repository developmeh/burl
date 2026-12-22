# Written for this set.

# Where the accounts of a billing service are.
module AccountUrls
  def account_url(part : String) : String
    "https://api.example.com/v2/accounts/#{part}"
  end
end
