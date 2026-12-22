# Written for this set.
require "http/server"
require "http/client"

# Shows an account; a class under it can say where accounts are.
class AnyAccountPage
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    part = context.request.query_params["account"]
    url = account_url(part)
    context.response.print HTTP::Client.get(url).body
  end

  def account_url(part : String) : String
    "https://api.example.com/v1/accounts/#{part}"
  end
end

# The accounts of the newer service.
class NewAccountPage < AnyAccountPage
  def account_url(part : String) : String
    "https://api.example.com/v2/accounts/#{part}"
  end
end
