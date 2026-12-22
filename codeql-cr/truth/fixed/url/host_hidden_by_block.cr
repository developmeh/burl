require "http/server"
require "http/client"

# Shows the status of the hosts a request lists that are known.
class ManyStatus
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    host = context.request.query_params["host"]? || ""
    hosts = context.request.query_params.fetch_all("also")
    if host == "www.example.com"
      hosts.each do |host|
        next unless host == "www.example.com"
        context.response.print HTTP::Client.new(host).get("/status").body
      end
    end
  end
end
