require "http/server"

# Says what kind of file is at the path a request gives.
class FileKind
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    path = context.request.query_params["path"]? || ""
    known = Process.run("file", ["--brief", "--", path]).success?
    context.response.print(known ? "known" : "unknown")
  end
end
