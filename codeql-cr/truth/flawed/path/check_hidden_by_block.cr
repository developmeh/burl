require "http/server"

# Serves the files a request names, when its first name is a plain one.
class ManyRead
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["name"]? || ""
    names = context.request.query_params.fetch_all("also")
    if name.matches?(/\A[A-Za-z0-9_-]+\z/)
      names.each { |name| context.response.print File.read(File.join(@root, name)) }
    end
  end
end
