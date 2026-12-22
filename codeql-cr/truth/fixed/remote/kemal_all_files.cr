require "http/server"
require "digest/sha256"

# Keeps every document of an upload under the name it came with.
#
# The first lines are a stand-in for Kemal, so that this file compiles with
# the standard library alone. They are not Kemal's code.
class UploadStandIn
  def filename : String?
    nil
  end
end

class ParamsStandIn
  def all_files : Hash(String, Array(UploadStandIn))
    {} of String => Array(UploadStandIn)
  end
end

class HTTP::Server::Context
  def params : ParamsStandIn
    ParamsStandIn.new
  end
end

def post(path : String, &block : HTTP::Server::Context -> _) : Nil
end

DIR = "/srv/site/uploads"

post "/uploads" do |env|
  env.params.all_files["docs[]"].each do |upload|
    File.write(File.join(DIR, Digest::SHA256.hexdigest(upload.filename.not_nil!)), "kept")
  end
  "kept"
end
