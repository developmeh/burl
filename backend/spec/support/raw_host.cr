require "socket"
require "./on_channel"

# A socket that says exactly what it is told to say, so the client's
# failure paths can be driven at all.
#
# `Burl::Serve::Host` is incapable of the answers below -- a body shorter
# than its `Content-Length`, a digest that does not match the bytes --
# and that is the point: the branches being tested are the ones that
# exist because *some other* host, or a network, can do those things.
# Driving them through the real server would mean adding a way to make
# it lie.
#
# It lives here rather than in one spec file because two suites need it:
# `serve_spec.cr` interrupts a `/burl` fetch with it and
# `rehydrate_spec.cr` interrupts a `/file/<hash>` one (#345). Those are
# the same interruption, and a second copy of a fixture is the same
# hazard as a second copy of a rule -- one of them gets a fix and the
# other keeps the bug.
def with_raw_host(head : String, body : Bytes, pair : Burl::Serve::HostKeyPair = Burl::Serve::HostKeyPair.generate, &)
  server = TCPServer.new("127.0.0.1", 0)
  spawn do
    while (tcp = server.accept?)
      socket = nil
      begin
        socket = StandIn.accept(tcp, pair)
        # Read the request off the socket before answering: a client that
        # is still writing its headers into a closed socket gets an
        # `EPIPE` rather than the response under test.
        while (line = socket.gets)
          break if line.strip.empty?
        end
        socket << head
        socket.write(body)
        socket.flush
      rescue
        # A client that hung up first is the case half of these examples
        # are deliberately creating.
      ensure
        socket ? (socket.close rescue nil) : tcp.close
      end
    end
  end
  Fiber.yield
  begin
    yield "http://127.0.0.1:#{server.local_address.port}"
  ensure
    server.close
  end
end
