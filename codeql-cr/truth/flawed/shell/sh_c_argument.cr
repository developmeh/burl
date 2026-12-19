require "http/server"

# Shows a desktop notification with the text a request gives.
class Notify
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    message = context.request.query_params["message"]? || ""
    Process.new("sh", args: ["-c", "notify-send #{message}"]).wait
    context.response.print "shown"
  end
end
