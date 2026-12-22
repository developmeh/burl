require "http/server"
require "http/client"

# Shows the status of the machine a request numbers.
class NumberedStatus
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    number = context.request.query_params["machine"]? || ""
    host = host_of(number.to_i64)
    context.response.print HTTP::Client.get("http://#{host}/status").body
  end

  private def host_of(number : Int64) : String
    number == 1 ? "one.example.com" : "two.example.com"
  end
end
