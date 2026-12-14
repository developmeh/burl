require "./spec_helper"
require "../src/burl_ui/router_state"

# Plan 1723: the window's own read of the service. A service that resets the
# connection must read as "no service answering" (router-6's state, from the
# saved list), not take the window down with an unhandled IO::Error.
describe Burl::UI::RouterWindow::ServiceSource do
  it "reports a service that resets the connection as not running, from the saved list" do
    # A socket path is capped at 107 bytes, so the dir's name is short.
    # `File.tempname` here came to 108 under the desk's suite dir about
    # half the time, and `UNIXServer.new` raised and left the dir behind
    # (plan 281, ROUTERRESETLEAK).
    dir = File.join(Dir.tempdir, "rr#{Random::Secure.hex(3)}")
    server = nil
    begin
      Dir.mkdir_p(dir)
      path = File.join(dir, "r.sock")
      listening = UNIXServer.new(path)
      server = listening
      spawn do
        while client = listening.accept?
          client.read_buffering = false; client.read_timeout = 2.seconds; client.read_byte rescue nil
          client.close
        end
      end
      client = Burl::Router::Control::Client.new(path, 2.seconds)
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      source = Burl::UI::RouterWindow::ServiceSource.new(client, settings)
      state = source.state
      state.running.should be_false
      state.problem.should be_nil
    ensure
      server.try(&.close)
      FileUtils.rm_rf(dir)
    end
  end
end
