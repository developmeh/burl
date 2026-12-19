require "http/server"

# Lists the files in the archive a request names.
class ArchiveList
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["archive"]? || ""
    command = "tar tf #{Process.quote(name)}"
    listed = system(command)
    context.response.print(listed ? "listed" : "failed")
  end
end
