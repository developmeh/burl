require "http/server"
require "http/client"

# Shows the first page of the site a request lists, or the status page.
class FirstPage
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    listed = context.request.query_params["urls"]? || ""
    url = first_url(listed)
    context.response.print HTTP::Client.get(url).body
  end

  private def first_url(listed : String) : String
    url = "https://www.example.com/status"
    listed.split(',').each do |part|
      return "https://www.example.com/#{part}" unless part.empty?
    end
    url
  end
end
