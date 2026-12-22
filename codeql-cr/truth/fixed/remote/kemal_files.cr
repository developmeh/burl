require "http/server"
require "digest/sha256"

# Keeps an uploaded document under the name it came with.
#
# The first lines are a stand-in for Kemal, so that this file compiles with
# the standard library alone. They are not Kemal's code.
class UploadStandIn
  def filename : String?
    nil
  end
end

class ParamsStandIn
  def files : Hash(String, UploadStandIn)
    {} of String => UploadStandIn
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

post "/upload" do |env|
  upload = env.params.files["doc"]
  File.write(File.join(DIR, Digest::SHA256.hexdigest(upload.filename.not_nil!)), "kept")
  "kept"
end
