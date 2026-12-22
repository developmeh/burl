require "http/server"
require "http/client"
require "json"
require "./remove"

# The server of a program that removes the background from an image.
# Synthetic: rewritten from the Python before the fix for
# https://github.com/advisories/GHSA-55v6-g8pm-pw4c. The page with the form
# and the options of the image model are left out.
class RemoveServer
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    case {context.request.method, context.request.path}
    when {"GET", "/api/remove"}  then get_index(context)
    when {"POST", "/api/remove"} then post_index(context)
    else                              call_next(context)
    end
  end

  # Removes the background from an image found at a URL.
  def get_index(context : HTTP::Server::Context) : Nil
    url = context.request.query_params["url"]
    HTTP::Client.get(url) do |response|
      file = response.body_io.getb_to_end
      im_without_bg(context, file)
    end
  end

  # Removes the background from an image sent in the request itself.
  def post_index(context : HTTP::Server::Context) : Nil
    file = context.request.body.not_nil!.getb_to_end
    im_without_bg(context, file)
  end

  private def im_without_bg(context : HTTP::Server::Context, content : Bytes) : Nil
    context.response.content_type = "image/png"
    context.response.write(Remove.remove(content, model: context.request.query_params["model"]? || "u2net"))
  end
end
