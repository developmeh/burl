require "http/server"
require "uri"

# Serves the static file the request's path names.
class StaticFiles
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    relative = URI.decode(context.request.path.lchop("/static/"))
    full = File.expand_path(File.join(@root, relative))
    raise ArgumentError.new("outside the folder") unless full.starts_with?("#{@root}/")
    context.response.print File.read(full)
  end
end
