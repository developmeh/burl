require "http/server"

# Makes a half-size copy of the image a request names.
class ImageShrink
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    source = context.request.query_params["image"]? || ""
    status = Process.run("convert #{source} -resize 50% small.png", shell: true)
    context.response.print(status.success? ? "done" : "failed")
  end
end
