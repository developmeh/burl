require "http/server"

# Saves an upload under the last part of the name its header gives.
class UploadSave
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.headers["X-File-Name"]? || "upload"
    body = context.request.body.try(&.gets_to_end) || ""
    File.write(File.join(@root, File.basename(name)), body)
    File.write(File.join(@root, "up-#{File.basename(name)}.upload"), body)
    File.write(File.join(@root, "copy-#{File.basename(name)}"), body)
    context.response.print "saved"
  end
end
