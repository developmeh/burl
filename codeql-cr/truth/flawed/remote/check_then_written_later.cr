require "http/server"

# Serves the page a file names when the script starts, until a request to the
# second server names another.
ROOT = "/srv/site/pages"
page = File.read("/etc/site/start").strip
raise ArgumentError.new("not a page name") unless page.matches?(/\A[a-z]+\z/)

pages = HTTP::Server.new do |context|
  context.response.print File.read(File.join(ROOT, page))
end

control = HTTP::Server.new do |context|
  page = context.request.query_params["page"]? || page
  context.response.print "ok"
end

pages.bind_tcp(8080)
control.bind_tcp(8081)
spawn { pages.listen }
control.listen
