require "./spec_helper"
require "../src/burl/router"

# Plan 1723, "the router window dies on an unhandled control-socket reset".
# A service that resets the connection under load made `Client#call` raise a
# bare `IO::Error` ("Connection reset by peer"), which nothing in the window
# rescues, so the window exited. Every caller already handles `Down`, so the
# client must say `Down` for a reset or a broken pipe, as it does for a socket
# nothing answers on.
#
# The fake below is deterministic: it accepts, waits for the first byte of the request
# and closes without reading the rest. On Linux a unix socket closed with
# unread data resets its peer, so the client's read fails with ECONNRESET.

private def with_resetting_server(&)
  dir = File.tempname("burl-router-reset")
  Dir.mkdir_p(dir)
  path = File.join(dir, "r.sock")
  server = UNIXServer.new(path)
  resets = 0
  done = Channel(Nil).new
  spawn do
    while client = server.accept?
      client.read_buffering = false; client.read_timeout = 2.seconds; client.read_byte rescue nil
      resets += 1
      client.close
    end
    done.send(nil)
  end
  begin
    yield path, -> { resets }
  ensure
    server.close
    done.receive
    FileUtils.rm_rf(dir)
  end
end

describe Burl::Router::Control::Client do
  it "says Down, not a bare IO::Error, when the service resets the connection" do
    with_resetting_server do |path, resets|
      client = Burl::Router::Control::Client.new(path, 2.seconds)
      # A write that races the close is a broken pipe, a read after it is a
      # reset or an EOF: every ordering has to read as the service not answering.
      20.times do
        expect_raises(Burl::Router::Control::Down) { client.call("list") }
      end
      # Assert the fixture fired: the fake closed on every call.
      resets.call.should eq(20)
    end
  end
end
