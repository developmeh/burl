# Written for this set.
require "http/server"
require "http/client"

# Shows an account, and logs where it came from.
class LoggedAccountPage
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    part = context.request.query_params["account"]
    url = logged(part) { |part| "https://#{part}/v2/account" }
    context.response.print HTTP::Client.get(url).body
  end

  def logged(part : String, &) : String
    url = yield part
    STDERR.puts "account from #{url}"
    url
  end
end
