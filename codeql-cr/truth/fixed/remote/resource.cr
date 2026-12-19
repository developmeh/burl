require "http/server"

# Serves the file the request's target names, under one folder.
class TargetFiles
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    target = context.request.resource.split("?").first
    full = File.expand_path(File.join(@root, target))
    raise ArgumentError.new("outside the folder") unless full.starts_with?("#{@root}/")
    context.response.print File.read(full)
  end
end
