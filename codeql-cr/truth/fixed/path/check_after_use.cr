require "http/server"

# Serves the cached entry a request names, if its name is well formed.
class CacheRead
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["key"]? || ""
    raise ArgumentError.new("not a cache key") unless name.matches?(/\A[0-9a-f]{64}\z/)
    data = File.read(File.join(@root, name))
    context.response.print data
  end
end
