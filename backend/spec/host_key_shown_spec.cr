require "./spec_helper"
require "file_utils"
require "../src/burl/serve"
require "../src/burl/cli"

# Plan 2622, HK6d (Paul, 2026-12-20: the new key everywhere it shows, once
# the computer offers one). A computer that offers a key pair at /host is
# shown by that pair's fingerprint, "v2:...", at the command line and in
# what `authenticate` hands a caller; one that offers none keeps its old
# fingerprint, "SHA256:...". The pin still compares the old key.
# --fingerprint takes either spelling, and a refusal answers in the
# spelling the person named.

# A computer on loopback that proves `key` at GET /host and gives the
# name "nixos". With `new_key` it also offers the key pair's public half
# and signs its reply, as an updated burl does; without, it is an older
# one. Every other path is 404. Each path asked is kept, in order.
private class Hk6dHome
  getter key : Burl::Serve::HostKey
  getter paths = [] of String

  def initialize(@key : Burl::Serve::HostKey = Burl::Serve::HostKey.generate, @new_key : Bool = true)
  end

  def listen(&)
    server = @new_key ? StandIn.on_channel(@key.pair) { |context| answer(context) } : StandIn.older { |context| answer(context) }
    address = server.bind_tcp("127.0.0.1", 0)
    spawn { server.listen }
    Fiber.yield
    begin
      yield "http://127.0.0.1:#{address.port}"
    ensure
      server.close
    end
  end

  private def answer(context : HTTP::Server::Context) : Nil
    request = context.request
    @paths << request.path
    nonce = request.headers[Burl::Serve::Host::NONCE_HEADER]?
    context.response.headers[Burl::Serve::Host::PROOF_HEADER] = @key.proof(nonce) if nonce
    unless request.path == "/host"
      context.response.status_code = 404
      return
    end
    said = {"v" => 1, "key" => @key.hex, "name" => "nixos"}
    if @new_key
      said["host_public_key"] = Base64.strict_encode(@key.pair.public_key)
      context.response.headers[Burl::Serve::Host::HOST_SIGNATURE_HEADER] = @key.pair.sign_reply("GET", "/host", 200, nonce || "")
    end
    context.response.content_type = "application/json"
    context.response.print(said.to_json)
  end
end

# Scratch known_hosts and known_host_keys.
private def hk6d_files(&)
  dir = File.join(Dir.tempdir, "hk6d-pins-#{Random::Secure.hex(4)}")
  Dir.mkdir(dir)
  begin
    yield File.join(dir, "known_hosts"), File.join(dir, "known_host_keys")
  ensure
    FileUtils.rm_rf(dir)
  end
end

# A scratch config folder, which is where every CLI network verb pins.
# Yields the folder burl's own files are in.
private def hk6d_config(&)
  base = File.tempname("hk6d-config")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = base
  begin
    yield File.join(base, "burl")
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(base)
  end
end

# A real host on loopback, serving a notebook with one note.
private def hk6d_host(&)
  with_test_db do |db|
    Burl::Notes.new(db.db).create(title: "Served", body: "one line", parent_id: nil)
    db.save
    gate = Burl::Serve::Gate.new
    host = Burl::Serve::Host.new(db, gate, log: nil)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield host, gate
    ensure
      host.close
    end
  end
end

private def hk6d_meet(url : String, known : String, keys : String, expect : String? = nil)
  Burl::Serve::Client.authenticate(url, "123456", expect, known, keys: keys)
end

describe "the fingerprint shown for a computer (plan 2622, HK6d)" do
  it "is the new key's at a computer that offers one, and the old key's at one that does not" do
    hk6d_files do |known, keys|
      updated = Hk6dHome.new
      updated.listen do |url|
        identity, _ = hk6d_meet(url, known, keys)
        identity.new_fingerprint.should eq(updated.key.pair.fingerprint)
        identity.shown_fingerprint.should eq(updated.key.pair.fingerprint)
        # The pin is still the old key's.
        identity.fingerprint.should eq(updated.key.fingerprint)
        Burl::Serve::KnownHosts.fingerprint_for("127.0.0.1", known).should eq(updated.key.fingerprint)
      end
    end
    older = Burl::Serve::HostKey.generate
    identity = Burl::Serve::Client::Identity.new(older.key, older.fingerprint)
    identity.new_fingerprint.should be_nil
    identity.shown_fingerprint.should eq(older.fingerprint)
  end

  it "is the key pair's for this machine's own host key" do
    key = Burl::Serve::HostKey.generate
    key.shown_fingerprint.should eq(key.pair.fingerprint)
    key.shown_fingerprint.should start_with("v2:")
  end

  it "reads the key pair's fingerprint from its file without minting one" do
    hk6d_config do |folder|
      Burl::Serve::HostKeyPair.fingerprint_at.should be_nil
      File.exists?(File.join(folder, "serve_host_key_ed25519")).should be_false
      minted = Burl::Serve::HostKey.load
      Burl::Serve::HostKeyPair.fingerprint_at.should eq(minted.pair.fingerprint)
    end
  end
end

describe "a fingerprint somebody named, in either spelling (plan 2622, HK6d, ruling 9)" do
  it "accepts the v2 spelling and the SHA256 spelling of the same computer" do
    hk6d_files do |known, keys|
      home = Hk6dHome.new
      home.listen do |url|
        _, first = hk6d_meet(url, known, keys, home.key.pair.fingerprint)
        first.should eq(Burl::Serve::KnownHosts::Verdict::Pinned)
        _, again = hk6d_meet(url, known, keys, home.key.fingerprint)
        again.should eq(Burl::Serve::KnownHosts::Verdict::Matched)
      end
    end
  end

  it "refuses a v2 fingerprint that is not the offered key, names both in v2, and pins nothing" do
    hk6d_files do |known, keys|
      home = Hk6dHome.new
      named = Burl::Serve::HostKeyPair.generate.fingerprint
      home.listen do |url|
        error = expect_raises(Burl::Serve::Client::OtherHost) { hk6d_meet(url, known, keys, named) }
        error.message.should eq("#{url} offered #{home.key.pair.fingerprint} and you named #{named}. Nothing was fetched")
      end
      File.exists?(known).should be_false
      File.exists?(keys).should be_false
    end
  end

  it "refuses a SHA256 fingerprint that is not the offered key, and names both in SHA256" do
    hk6d_files do |known, keys|
      home = Hk6dHome.new
      named = Burl::Serve::HostKey.generate.fingerprint
      home.listen do |url|
        error = expect_raises(Burl::Serve::Client::OtherHost) { hk6d_meet(url, known, keys, named) }
        error.message.should eq("#{url} offered #{home.key.fingerprint} and you named #{named}. Nothing was fetched")
      end
      File.exists?(known).should be_false
    end
  end

  it "says to update a computer with no key pair, whatever fingerprint was named, and pins nothing" do
    hk6d_files do |known, keys|
      home = Hk6dHome.new(new_key: false)
      home.listen do |url|
        {Burl::Serve::HostKeyPair.generate.fingerprint, home.key.fingerprint}.each do |named|
          error = expect_raises(Burl::Serve::Client::OlderHome) { hk6d_meet(url, known, keys, named) }
          error.message.should eq("Update burl on 127.0.0.1, then pull again.")
        end
      end
      File.exists?(known).should be_false
      home.paths.should be_empty
    end
  end
end

describe "the old key changed (plan 2622, HK6d, Paul's sentence S3)" do
  it "names the new key kept and the new key offered when both sides have one, and the known_hosts line to remove" do
    hk6d_files do |known, keys|
      first = Hk6dHome.new
      first.listen { |url| hk6d_meet(url, known, keys) }
      second = Hk6dHome.new
      second.listen do |url|
        error = expect_raises(Burl::Serve::KnownHosts::Mismatch) { hk6d_meet(url, known, keys) }
        error.message.should eq(
          "the host key for 127.0.0.1 changed: kept #{first.key.pair.fingerprint}, offered #{second.key.pair.fingerprint}. " \
          "Nothing was fetched. If this is not the machine you meant, stop; if it is, " \
          "remove the 127.0.0.1 line from #{known}")
      end
    end
  end

  it "meets the computer again once that known_hosts line is removed, and keeps its new key" do
    hk6d_files do |known, keys|
      first = Hk6dHome.new
      first.listen { |url| hk6d_meet(url, known, keys) }
      second = Hk6dHome.new
      second.listen do |url|
        expect_raises(Burl::Serve::KnownHosts::Mismatch) { hk6d_meet(url, known, keys) }
        File.delete(known)
        identity, verdict = hk6d_meet(url, known, keys)
        verdict.should eq(Burl::Serve::KnownHosts::Verdict::Pinned)
        identity.meeting.should eq(Burl::Serve::KnownHostKeys::Meeting::Learned)
        kept = Burl::Serve::KnownHostKeys.entry_for("127.0.0.1", known, keys).should_not be_nil
        kept.fingerprint.should eq(second.key.pair.fingerprint)
      end
    end
  end

  it "says to update the computer that answers with no channel, and leaves what is kept as it is" do
    hk6d_files do |known, keys|
      first = Hk6dHome.new
      first.listen { |url| hk6d_meet(url, known, keys) }
      before = {File.read(known), File.read(keys)}
      second = Hk6dHome.new(new_key: false)
      second.listen do |url|
        expect_raises(Burl::Serve::Client::OlderHome, "Update burl on 127.0.0.1, then pull again.") { hk6d_meet(url, known, keys) }
      end
      second.paths.should be_empty
      {File.read(known), File.read(keys)}.should eq(before)
    end
  end

  it "keeps the old fingerprints in the sentence when no new key was kept" do
    hk6d_files do |known, keys|
      first = Burl::Serve::HostKey.generate
      second = Hk6dHome.new
      second.listen do |url|
        Burl::Serve::KnownHosts.check!(url, first.fingerprint, known)
        error = expect_raises(Burl::Serve::KnownHosts::Mismatch) { hk6d_meet(url, known, keys) }
        error.message.to_s.should contain("changed: pinned #{first.fingerprint}, offered #{second.key.fingerprint}. ")
      end
    end
  end

  # The new key is the one that says who answered (plan 2622, CH3).
  it "is no change when the new key is the one kept, and leaves the pin as it is" do
    hk6d_files do |known, keys|
      first = Hk6dHome.new
      first.listen { |url| hk6d_meet(url, known, keys) }
      # Another old key beside the same key pair.
      second = Hk6dHome.new(Burl::Serve::HostKey.new(Random::Secure.random_bytes(32), first.key.pair))
      second.listen do |url|
        identity, verdict = hk6d_meet(url, known, keys)
        verdict.should eq(Burl::Serve::KnownHosts::Verdict::Matched)
        identity.meeting.should eq(Burl::Serve::KnownHostKeys::Meeting::Matched)
        Burl::Serve::KnownHosts.fingerprint_for("127.0.0.1", known).should eq(first.key.fingerprint)
      end
    end
  end
end

describe "burl-backend's host line (plan 2622, HK6d)" do
  it "prints the new fingerprint, and at a first meeting names the folder both pin files are in (Paul's S2)" do
    hk6d_config do |folder|
      hk6d_host do |host, gate|
        shown = host.host_key.pair.fingerprint
        stdout, stderr = IO::Memory.new, IO::Memory.new
        Burl::CLI.run(["roots", host.base_url, "--code=#{gate.code}"], stdout, stderr).should eq(Burl::CLI::OK)
        stdout.to_s.lines.should contain("host #{shown} (new; pinned in #{folder})")
        stderr.to_s.should be_empty

        stdout = IO::Memory.new
        Burl::CLI.run(["roots", host.base_url, "--code=#{gate.code}"], stdout, stderr).should eq(Burl::CLI::OK)
        stdout.to_s.lines.should contain("host #{shown} (pinned)")
        stdout.to_s.should_not contain(host.host_key.fingerprint)
      end
    end
  end

  it "says to update a computer that has no channel, with no host line, also where it was pinned" do
    hk6d_config do |folder|
      older = Hk6dHome.new(new_key: false)
      older.listen do |url|
        Burl::Serve::KnownHosts.check!(url, older.key.fingerprint, File.join(folder, "known_hosts"))
        stdout, stderr = IO::Memory.new, IO::Memory.new
        Burl::CLI.run(["roots", url, "--code=123456"], stdout, stderr).should eq(Burl::CLI::REFUSED)
        stdout.to_s.should be_empty
        stderr.to_s.should eq("burl-backend: Update burl on 127.0.0.1, then pull again.\n")
      end
    end
  end

  it "takes --fingerprint in the v2 spelling, and stops at the older spelling, naming both" do
    hk6d_config do |folder|
      hk6d_host do |host, gate|
        run = ->(named : String) do
          stdout, stderr = IO::Memory.new, IO::Memory.new
          status = Burl::CLI.run(["roots", host.base_url, "--code=#{gate.code}", "--fingerprint=#{named}"], stdout, stderr)
          {status, stderr.to_s}
        end
        older, newer = host.host_key.fingerprint, host.host_key.pair.fingerprint
        status, said = run.call(older)
        status.should eq(Burl::CLI::REFUSED)
        said.should contain("offered #{newer} and you named #{older}. Nothing was fetched")
        File.exists?(File.join(folder, "known_hosts")).should be_false
        run.call(newer).should eq({Burl::CLI::OK, ""})
      end
    end
  end

  it "refuses a v2 --fingerprint that is not the computer's, and pins nothing" do
    hk6d_config do |folder|
      hk6d_host do |host, gate|
        named = Burl::Serve::HostKeyPair.generate.fingerprint
        stdout, stderr = IO::Memory.new, IO::Memory.new
        Burl::CLI.run(["roots", host.base_url, "--code=#{gate.code}", "--fingerprint=#{named}"], stdout, stderr)
          .should eq(Burl::CLI::REFUSED)
        stderr.to_s.should contain("offered #{host.host_key.pair.fingerprint} and you named #{named}. Nothing was fetched")
        File.exists?(File.join(folder, "known_hosts")).should be_false
      end
    end
  end

  it "shows v2 in the usage line of every verb that takes --fingerprint" do
    Burl::CLI::USAGE.scan("[--fingerprint=v2:...]").size.should eq(6)
    Burl::CLI::USAGE.should_not contain("--fingerprint=SHA256")
  end
end
