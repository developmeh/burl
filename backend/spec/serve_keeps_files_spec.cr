require "./spec_helper"
require "./support/on_channel"
require "../src/burl/serve"

# A host says on `GET /roots` that it keeps what a sent copy has only by
# name. A sender stops on anything else.

private def kf_host(&)
  base = File.tempname("burl-keeps-config")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = base
  begin
    with_test_db do |home|
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(home, gate, log: nil)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield host, gate
      ensure
        host.close
      end
    end
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(base)
  end
end

private def kf_get(host : Burl::Serve::Host, path : String, code : String) : HTTP::Client::Response
  OnChannel.get("#{host.base_url}#{path}", headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code})
end

describe "a host's word on /roots that it keeps files" do
  it "is said to an admitted caller, and read by the client" do
    kf_host do |host, gate|
      kf_get(host, "/roots", gate.code).headers[Burl::Serve::Host::KEEPS_FILES_HEADER]?.should eq("on")
      Burl::Serve::Client.roots(host.base_url, gate.code).keeps_files.should be_true
    end
  end

  it "is not said to a refused caller, nor on the home page" do
    kf_host do |host, gate|
      refused = kf_get(host, "/roots", "not a code")
      refused.status_code.should eq(401)
      refused.headers[Burl::Serve::Host::KEEPS_FILES_HEADER]?.should be_nil
      kf_get(host, "/", gate.code).headers[Burl::Serve::Host::KEEPS_FILES_HEADER]?.should be_nil
    end
  end

  it "counts only the exact value, so anything else reads as missing" do
    name = Burl::Serve::Host::KEEPS_FILES_HEADER
    Burl::Serve::Client.keeps_files?(HTTP::Headers{name => "on"}).should be_true
    {HTTP::Headers.new, HTTP::Headers{name => "off"}, HTTP::Headers{name => "ON"},
     HTTP::Headers{name => "yes"}, HTTP::Headers{name => ""}}.each do |headers|
      Burl::Serve::Client.keeps_files?(headers).should be_false
    end
  end

  it "is read as missing from a host that does not say it" do
    kf_host do |host, gate|
      host.says_keeps_files = false
      Burl::Serve::Client.roots(host.base_url, gate.code).keeps_files.should be_false
    end
  end
end
