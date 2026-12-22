# Written for this set.
require "http/server"
require "http/client"

# Shows an account, by its number or by its name.
class NamedAccountPage
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    part = context.request.query_params["account"]
    url = account_url(part)
    context.response.print HTTP::Client.get(url).body
  end

  def account_url(part : String) : String
    url = "https://api.example.com/v2/accounts/#{part}"
    return url if part.to_i?
    "https://api.example.com/v2/names/#{part}"
  end
end
