require "http/server"
require "http/client"
require "json"

# A dashboard's proxy to GitHub's API, which sends the user's token with
# each request. Synthetic: rewritten from the TypeScript before the fix for
# CVE-2026-71425 (https://github.com/advisories/GHSA-7jvc-9xq8-frff). The
# login, the forwarded headers and the error replies are left out.
class GitHubProxy
  include HTTP::Handler

  def initialize(@token : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    request = context.request
    payload = JSON.parse(request.body.not_nil!)
    endpoint = payload["endpoint"].as_s

    github_url = "https://api.github.com#{endpoint}"
    if request.method == "GET"
      query = request.query_params.to_s
      github_url += "?#{query}" unless query.empty?
    end

    headers = HTTP::Headers{"Authorization" => "token #{@token}"}
    response = HTTP::Client.exec(request.method, github_url, headers: headers)
    context.response.status_code = response.status_code
    context.response.print response.body
  end
end
