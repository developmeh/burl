require "http/server"

# Keeps the last page a request asked for; on a signal it goes back to the
# first page and prints it.
ROOT = "/srv/site/pages"
last = "index"

server = HTTP::Server.new do |context|
  last = context.request.query_params["page"]? || "index"
  context.response.print "ok"
end

Signal::HUP.trap do
  last = "index"
  puts File.read(File.join(ROOT, last))
end

server.bind_tcp(8080)
server.listen
