require "http/server"

# Serves a file by a cleaned name, or by the name as given when asked to.
class RawOrClean
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["name"]? || ""
    clean = name.gsub(/[^A-Za-z0-9_-]/, "_")
    clean = name if context.request.query_params.has_key?("raw")
    context.response.print File.read(File.join(@root, clean))
  end
end
