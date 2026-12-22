require "http/server"

# Keeps the last page a request asked for, and prints it when the server stops.
ROOT = "/srv/site/pages"
last = "index"

server = HTTP::Server.new do |context|
  last = context.request.query_params["page"]? || "index"
  context.response.print "ok"
end

Signal::HUP.trap do
  last = "index"
end

server.bind_tcp(8080)
server.listen
puts File.read(File.join(ROOT, last))
