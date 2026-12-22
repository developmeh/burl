require "http/server"

# Serves the page a request header names.
#
# The first lines are a stand-in for Kemal's route word, so that this file
# compiles with the standard library alone. They are not Kemal's code.
def get(path : String, &block : HTTP::Server::Context -> _) : Nil
end

ROOT  = "/srv/site/pages"
NAMES = {"home" => "index.html", "about" => "about.html"}

get "/h" do |env|
  name = env.request.headers["X-Name"]
  File.read(File.join(ROOT, NAMES[name]? || "index.html"))
end
