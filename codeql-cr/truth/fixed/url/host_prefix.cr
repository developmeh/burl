# Rewritten from github/codeql ruby/ql/test/query-tests/security/cwe-918/ServerSideRequestForgery.rb:26 (MIT).
require "http/server"
require "http/client"

# Records a login under the path a request names.
class LoginPost
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    path = context.request.query_params["path"]
    HTTP::Client.post("https://users.example.com/#{path}")
  end
end
