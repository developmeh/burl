require "http/server"
require "http/client"
require "json"
require "uri"

# A dashboard's proxy to GitHub's API, which sends the user's token with
# each request. Synthetic: rewritten from the TypeScript of the fix for
# CVE-2026-71425 (https://github.com/advisories/GHSA-7jvc-9xq8-frff). The
# login, the forwarded headers and the error replies are left out.
class GitHubProxy
  include HTTP::Handler

  GITHUB_API_ORIGIN = "https://api.github.com"

  def initialize(@token : String)
  end

  def build_github_url(endpoint : String, query_params : URI::Params) : String?
    return nil unless endpoint.starts_with?("/")

    url = URI.parse(GITHUB_API_ORIGIN).resolve(endpoint)

    return nil unless url.scheme == "https" && url.host == "api.github.com" && url.port.nil?

    url.query = query_params.to_s unless query_params.empty?
    url.to_s
  end

  def call(context : HTTP::Server::Context) : Nil
    request = context.request
    payload = JSON.parse(request.body.not_nil!)
    endpoint = payload["endpoint"].as_s

    query_params = URI::Params.new
    query_params = request.query_params if request.method == "GET"

    github_url = build_github_url(endpoint, query_params)
    unless github_url
      context.response.respond_with_status(400, "GitHub endpoint must be a path under api.github.com")
      return
    end

    headers = HTTP::Headers{"Authorization" => "token #{@token}"}
    response = HTTP::Client.exec(request.method, github_url, headers: headers)
    context.response.status_code = response.status_code
    context.response.print response.body
  end
end
