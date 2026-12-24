require "./spec_helper"
require "file_utils"
require "../src/burl/serve"

# A fingerprint the caller names, as a Serve row shows one, is required of
# the connection itself (plan 411, SLICE SERVELAST): a host that cannot
# prove that key is sent nothing, a typed code included.

private def with_expect_folder(&)
  dir = File.tempname("burl-expect-first")
  Dir.mkdir_p(dir)
  begin
    yield File.join(dir, "known_hosts"), File.join(dir, "known_host_keys")
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def with_expect_host(&)
  asked = [] of String
  server = StandIn.on_channel do |context|
    asked << context.request.path
    context.response.status_code = 404
  end
  port = server.bind_tcp("127.0.0.1", 0).port
  spawn { server.listen }
  Fiber.yield
  begin
    with_expect_folder { |known, keys| yield "http://127.0.0.1:#{port}", asked, known, keys }
  ensure
    server.close
  end
end

describe "Burl::Serve::Client.authenticate with a named new key" do
  it "sends a typed code to no host that does not prove it" do
    with_expect_host do |url, asked, known, keys|
      named = Burl::Serve::HostKeyPair.generate.fingerprint
      expect_raises(Burl::Serve::Client::OtherHost) do
        Burl::Serve::Client.authenticate(url, "123456", named, known, keys: keys)
      end
      asked.should be_empty
      File.exists?(known).should be_false
    end
  end

  it "control: goes on at a host that proves the named key, as 1.85 serves it" do
    with_expect_folder do |known, keys|
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Start", body: "Start")
        db.save
        gate = Burl::Serve::Gate.new
        host = Burl::Serve::Host.new(db, gate, log: nil)
        host.bind("127.0.0.1", 0)
        spawn { host.listen }
        Fiber.yield
        begin
          shown = host.host_key.pair.fingerprint
          identity, _ = Burl::Serve::Client.authenticate(host.base_url, gate.code, shown, known, keys: keys)
          identity.new_fingerprint.should eq(shown)
        ensure
          host.close
        end
      end
    end
  end

  it "still says to update a host from before the channel, as 1.84 is" do
    server = StandIn.older { |context| context.response.status_code = 404 }
    port = server.bind_tcp("127.0.0.1", 0).port
    spawn { server.listen }
    Fiber.yield
    begin
      with_expect_folder do |known, keys|
        named = Burl::Serve::HostKeyPair.generate.fingerprint
        expect_raises(Burl::Serve::Client::OlderHome) do
          Burl::Serve::Client.authenticate("http://127.0.0.1:#{port}", "123456", named, known, keys: keys)
        end
      end
    ensure
      server.close
    end
  end

  # Nothing listens at the address, so any connection would raise another
  # error than the one expected.
  it "stops before it connects where the key kept for the address is not the named one" do
    closed = TCPServer.new("127.0.0.1", 0)
    url = "http://127.0.0.1:#{closed.local_address.port}"
    closed.close
    with_expect_folder do |known, keys|
      kept = Burl::Serve::HostKeyPair.generate.fingerprint
      named = Burl::Serve::HostKeyPair.generate.fingerprint
      Burl::Serve::KnownHosts.check!(url, kept, known)
      said = expect_raises(Burl::Serve::KnownHosts::Mismatch) do
        Burl::Serve::Client.authenticate(url, "123456", named, known, keys: keys)
      end
      # The sentence for a changed key, which says how to go on.
      said.message.should eq(Burl::Serve::KnownHostKeys.changed("127.0.0.1", kept, named, known).message)
    end
  end
end
