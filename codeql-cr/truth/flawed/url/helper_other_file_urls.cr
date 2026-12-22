# Written for this set.

# Where the accounts of a billing service are.
module AccountUrls
  def account_url(part : String) : String
    "https://#{part}/v2/account"
  end
end
