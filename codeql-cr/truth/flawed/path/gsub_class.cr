require "http/server"

# Serves a file by a name with odd characters turned to underscores.
class CleanName
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["name"]? || ""
    clean = name.gsub(/[^A-Za-z0-9_.\/-]/, "_")
    context.response.print File.read(File.join(@root, clean))
  end
end
