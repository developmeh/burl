require "http/server"

# Serves the page a request header names.
#
# The first lines are a stand-in for Kemal's route word, so that this file
# compiles with the standard library alone. They are not Kemal's code.
def get(path : String, &block : HTTP::Server::Context -> _) : Nil
end

ROOT = "/srv/site/pages"

get "/h" do |env|
  name = env.request.headers["X-Name"]
  File.read(File.join(ROOT, name))
end
