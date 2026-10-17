require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

class Burl::UI::App
  def sc_step(step : String) : Nil
    run_script(step)
  end

  # A host on a free loopback port, as `busy_writes_spec.cr`'s `bw_serve!`
  # builds one: bound, so the port accepts a connection, and never
  # advertised, because a loopback bind announces nothing.
  def sc_serve! : Int32
    host = Burl::Serve::Host.new(@db, log: nil)
    host.bind("127.0.0.1", 0)
    @serve_host = host
    host.address.not_nil!.port
  end

  def sc_serving? : Bool
    !@serve_host.nil?
  end
end

private def answers?(port : Int32) : Bool
  TCPSocket.new("127.0.0.1", port).close
  true
rescue Socket::ConnectError
  false
end

# BUG DISCLOOSE, item 1. Every way this window stops using a database
# stops its server first (#394): a running host reads `@db`, and a host
# left running after the close publishes a closed connection.
describe "closing a database while serving" do
  it "stops the server when the new-empty-database action runs" do
    previous = ENV["BURL_UI_SETTINGS"]?
    with_test_dir do |dir|
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        with_test_db do |db|
          app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
          port = app.sc_serve!
          # The presence control: the port answers while the host runs.
          answers?(port).should be_true
          app.sc_step("new-empty-database")
          app.sc_serving?.should be_false
          answers?(port).should be_false
        end
      ensure
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end
end
