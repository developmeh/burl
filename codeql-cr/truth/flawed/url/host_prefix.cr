# Rewritten from github/codeql ruby/ql/test/query-tests/security/cwe-918/ServerSideRequestForgery.rb:11 (MIT).
require "http/server"
require "http/client"

# Records a login with the service a request names.
class LoginPost
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    domain = context.request.query_params["domain"]
    HTTP::Client.post("#{domain}/logins")
  end
end
