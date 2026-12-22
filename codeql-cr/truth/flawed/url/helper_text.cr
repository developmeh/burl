# Written for this set.
require "http/server"
require "http/client"

# Shows an account of a billing service.
class AccountPage
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    part = context.request.query_params["account"]
    url = account_url(part)
    context.response.print HTTP::Client.get(url).body
  end

  def account_url(part : String) : String
    "https://#{part}/v2/account"
  end
end
