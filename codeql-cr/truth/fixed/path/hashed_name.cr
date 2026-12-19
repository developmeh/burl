require "http/server"
require "digest/sha256"

# Keeps the body of a request in a file named for the key it gives.
class KeyedStore
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    key = context.request.query_params["key"]? || ""
    body = context.request.body.try(&.gets_to_end) || ""
    File.write(File.join(@root, Digest::SHA256.hexdigest(key)), body)
    context.response.print "kept"
  end
end
