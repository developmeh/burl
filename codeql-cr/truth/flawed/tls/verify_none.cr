# Rewritten from github/codeql ruby/ql/test/query-tests/security/cwe-295/HttpClient.rb:14-16 (MIT).
require "http/client"

# Reads the front page of a host.
class FrontPage
  def page(host : String) : String
    context = OpenSSL::SSL::Context::Client.new
    context.verify_mode = OpenSSL::SSL::VerifyMode::NONE
    HTTP::Client.new(host, tls: context).get("/").body
  end
end
