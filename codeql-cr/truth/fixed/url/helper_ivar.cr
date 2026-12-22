# Written for this set.
require "http/server"
require "http/client"

# Shows an account, and keeps its URL for the page's footer.
class FooterAccountPage
  include HTTP::Handler

  @url = ""

  def call(context : HTTP::Server::Context) : Nil
    part = context.request.query_params["account"]
    url = account_url(part)
    context.response.print HTTP::Client.get(url).body
    context.response.print "from #{@url}"
  end

  def account_url(part : String) : String
    @url = "https://api.example.com/v2/accounts/#{part}"
    @url
  end
end
