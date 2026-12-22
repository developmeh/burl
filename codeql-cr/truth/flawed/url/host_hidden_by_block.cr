require "http/server"
require "http/client"

# Shows the status of the hosts a request lists, when its first is known.
class ManyStatus
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    host = context.request.query_params["host"]? || ""
    hosts = context.request.query_params.fetch_all("also")
    if host == "www.example.com"
      hosts.each do |host|
        context.response.print HTTP::Client.new(host).get("/status").body
      end
    end
  end
end
