# Written for this set.
require "http/server"
require "http/client"

# Shows an account, and logs where it came from.
class LoggedAccountPage
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    part = context.request.query_params["account"]
    url = logged(part) { |part| "https://api.example.com/v2/accounts/#{part}" }
    context.response.print HTTP::Client.get(url).body
  end

  def logged(part : String, &) : String
    url = yield part
    STDERR.puts "account from #{url}"
    url
  end
end
