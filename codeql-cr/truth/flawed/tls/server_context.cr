# Written for this set.
require "http/server"

# Serves pages over TLS.
class PageServer
  def bind(server : HTTP::Server) : Nil
    context = OpenSSL::SSL::Context::Server.new
    context.verify_mode = OpenSSL::SSL::VerifyMode::NONE
    server.bind_tls("127.0.0.1", 8443, context)
  end
end
