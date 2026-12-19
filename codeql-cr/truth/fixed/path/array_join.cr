require "http/server"

# Writes an export under the name a request gives.
class ExportWrite
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["name"]? || ""
    raise ArgumentError.new("not a file name") unless name.matches?(/\A[A-Za-z0-9_-]+(\.[A-Za-z0-9]+)?\z/)
    target = [@root, "exports", name].join("/")
    File.write(target, "exported")
    context.response.print "written"
  end
end
