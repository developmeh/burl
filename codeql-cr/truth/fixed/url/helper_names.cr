require "http/server"
require "http/client"

# Shows the status of the region a request names, or of the main one.
class RegionStatus
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    region = context.request.query_params["region"]? || ""
    host = host_for(region)
    context.response.print HTTP::Client.get("https://#{host}/status").body
  end

  private def host_for(region : String) : String
    case region
    when "eu" then "eu.example.com"
    when "us" then "us.example.com"
    else           "www.example.com"
    end
  end
end
