require "http/server"

# Two servers in one script, each serving a file its request names.
ROOT = "/srv/site/pages"

pages = HTTP::Server.new do |context|
  name = context.request.query_params["name"]? || ""
  next context.response.respond_with_status(400) unless name.matches?(/\A[a-z]+\z/)
  context.response.print File.read(File.join(ROOT, name))
end

drafts = HTTP::Server.new do |context|
  name = context.request.query_params["name"]? || ""
  context.response.print File.read(File.join(ROOT, "drafts", name))
end

pages.bind_tcp(8080)
drafts.bind_tcp(8081)
spawn { pages.listen }
drafts.listen
