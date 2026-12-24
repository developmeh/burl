require "./spec_helper"
require "file_utils"
require "../src/burl/serve"

# A fingerprint the caller names, as a Serve row shows one, is required of
# the connection itself (plan 411, SLICE SERVELAST): a host that cannot
# prove that key is sent nothing, a typed code included.

private def with_expect_host(&)
  asked = [] of String
  server = StandIn.on_channel do |context|
    asked << context.request.path
    context.response.status_code = 404
  end
  port = server.bind_tcp("127.0.0.1", 0).port
  spawn { server.listen }
  Fiber.yield
  dir = File.tempname("burl-expect-first")
  Dir.mkdir_p(dir)
  begin
    yield "http://127.0.0.1:#{port}", asked, File.join(dir, "known_hosts"), File.join(dir, "known_host_keys")
  ensure
    server.close
    FileUtils.rm_rf(dir)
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
end
