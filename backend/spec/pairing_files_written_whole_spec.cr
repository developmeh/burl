require "./spec_helper"
require "file_utils"
require "../src/burl/serve"
require "../src/burl/phone_pair"

# Plan 2622, CH3: the files that say which computers this one is paired
# with are replaced whole. Helpers are prefixed `pfw_`.

private class PfwStopped < Exception; end

private PFW_KEY = Burl::PhoneEngine::Key.new("SHA256:home", "a1" * 16)

private def pfw_record(addresses : Array(String)) : Burl::PhoneEngine::Paired
  hosts = addresses.map { |address| Burl::PhoneEngine::PairedHost.new("SHA256:old-#{address}", address, "v2:new-#{address}", "SHA256:home", 1_800_000_000_i64) }
  Burl::PhoneEngine::Paired.new("SHA256:home", "nixos", Bytes.new(32, 7_u8), hosts.first.host_fingerprint, hosts.first.address,
    Time.utc(2026, 12, 22), "a1" * 16, hosts)
end

private def pfw_addresses(store : String) : Array(String)
  Burl::PhoneEngine.pairing(store, PFW_KEY).not_nil!.hosts.map(&.address)
end

private def pfw_dir(&)
  dir = File.join(Dir.tempdir, "pfw-#{Random::Secure.hex(4)}")
  Dir.mkdir(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

describe "a phone's pairing record" do
  it "is the one before when a write stops before its end" do
    pfw_dir do |store|
      Burl::PhoneEngine.keep_record!(store, pfw_record(["http://192.0.2.1:7373"]))
      two = pfw_record(["http://192.0.2.1:7373", "http://192.0.2.2:7373"])
      expect_raises(PfwStopped) { Burl::PhoneEngine.keep_record!(store, two, -> { raise PfwStopped.new }) }
      pfw_addresses(store).should eq(["http://192.0.2.1:7373"])
      Burl::PhoneEngine.pairings(store).size.should eq(1)
      Burl::PhoneEngine.keep_record!(store, two)
      pfw_addresses(store).size.should eq(2)
    end
  end

  # A second write that starts and ends inside the first.
  it "is one of the two, whole, when two writes overlap" do
    pfw_dir do |store|
      inner = pfw_record(["http://192.0.2.2:7373"])
      outer = pfw_record(["http://192.0.2.1:7373"])
      Burl::PhoneEngine.keep_record!(store, outer, -> { Burl::PhoneEngine.keep_record!(store, inner) })
      pfw_addresses(store).should eq(["http://192.0.2.1:7373"])
      Dir.children(File.join(store, Burl::PhoneEngine::PAIRINGS_DIR)).should eq([PFW_KEY.file_name])
    end
  end
end

describe "the pins of this computer" do
  it "keep every other line, and the file's comments, when one address is dropped" do
    pfw_dir do |dir|
      known = File.join(dir, "known_hosts")
      File.write(known, "# mine\n192.0.2.1 SHA256:one\n\n192.0.2.2 SHA256:two\n192.0.2.3 SHA256:three")
      Burl::Serve::KnownHosts.unpin!("192.0.2.2", known)
      File.read(known).should eq("# mine\n192.0.2.1 SHA256:one\n\n192.0.2.3 SHA256:three\n")
      Dir.children(dir).should eq(["known_hosts"])
    end
  end
end
