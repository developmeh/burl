require "http/server"
require "http/client"
require "json"
require "socket"
require "uri"
require "./remove"

# The server of a program that removes the background from an image.
# Synthetic: rewritten from the Python after the fix for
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

  private def private_ip?(host : String) : Bool
    resolved = Socket::Addrinfo.resolve(host, "http", type: Socket::Type::STREAM)
    resolved.each do |item|
      ip = item.ip_address
      if ip.private? || ip.loopback? || ip.link_local? || ip.unspecified?
        return true
      end
    end
    false
  rescue Socket::Error
    true
  end

  private def validate_url(url : String) : Nil
    parsed = URI.parse(url)
    unless parsed.scheme.in?("http", "https")
      raise ArgumentError.new("Only http and https URLs are allowed.")
    end
    hostname = parsed.hostname
    if hostname.nil? || hostname.empty?
      raise ArgumentError.new("Invalid URL: missing hostname.")
    end
    if private_ip?(hostname)
      raise ArgumentError.new("Requests to private/internal addresses are not allowed.")
    end
  end

  # Removes the background from an image found at a URL.
  def get_index(context : HTTP::Server::Context) : Nil
    url = context.request.query_params["url"]
    begin
      validate_url(url)
    rescue e : ArgumentError | URI::Error
      context.response.respond_with_status(400, e.message)
      return
    end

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
