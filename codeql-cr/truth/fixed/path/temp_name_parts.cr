require "http/server"
require "random/secure"

# Makes an empty scratch file named from a prefix and an extension.
module ScratchFile
  def self.create(dir : String, prefix : String, extension : String) : String
    raise ArgumentError.new("bad prefix or extension") unless prefix.matches?(/\A[A-Za-z0-9_-]+\z/) && extension.matches?(/\A(\.[A-Za-z0-9]+)?\z/)
    path = File.join(dir, "#{prefix}-#{Random::Secure.hex(8)}#{extension}")
    File.write(path, "")
    path
  end
end

# Makes a scratch file with the prefix and extension a request gives.
class ScratchMake
  include HTTP::Handler

  def initialize(@dir : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    prefix = context.request.query_params["prefix"]? || "scratch"
    extension = context.request.query_params["ext"]? || ""
    context.response.print ScratchFile.create(@dir, prefix, extension)
  end
end
