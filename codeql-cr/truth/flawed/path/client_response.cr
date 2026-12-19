require "http/client"

# Saves the file a mirror says is current, under the name the mirror gives.
class MirrorFetch
  def initialize(@root : String, @base : String)
  end

  def fetch : Nil
    response = HTTP::Client.get("#{@base}/current")
    name = response.headers["X-File-Name"]? || "current"
    File.write(File.join(@root, name), response.body)
  end
end
