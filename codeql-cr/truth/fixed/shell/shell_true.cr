require "http/server"

# Makes a half-size copy of the image a request names.
class ImageShrink
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    source = context.request.query_params["image"]? || ""
    status = Process.run("convert", ["-resize", "50%", "--", source, "small.png"])
    context.response.print(status.success? ? "done" : "failed")
  end
end
