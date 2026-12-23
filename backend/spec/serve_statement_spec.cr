require "./spec_helper"
require "file_utils"
require "../src/burl/cli"

# Plan 2622, HK7 S1: `burl-backend serve`, and the systemd unit that runs
# it, carries home's root's signed statement for this computer's host key in
# /host, as the Serve panel and the router do, so a paired phone or desk can
# move to the new key there. It reads the one stored for the root this file
# reads and signs none. A statement stored while it runs is carried from the
# next /host on, because a serve can run for weeks.
#
# `serve` never returns, so it runs in a fiber left sleeping, as in
# serve_receive_line_spec; each listens on a port of its own.

private def sst_signer(name : String) : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, "")
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

private def sst_env(&)
  base = File.tempname("burl-spec-sst")
  Dir.mkdir_p(base)
  saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME", "XDG_RUNTIME_DIR"}.map { |v| {v, ENV[v]?} }
  saved.each { |(var, _)| ENV[var] = File.join(base, var.downcase) }
  Dir.mkdir(File.join(base, "xdg_runtime_dir"), 0o700)
  begin
    yield base
  ensure
    saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
    FileUtils.rm_rf(base)
  end
end

# `serve` on a notebook whose file reads `root` (nil: identity off). Yields
# the address it printed; the block asks it for /host with `sst_statement`.
private def sst_serve(base : String, root : Burl::Identity::Root?, &)
  Burl::Identity::Config.new(global: root).save! if root
  path = File.join(base, "n.burl")
  Burl::Database.create(path).close
  stdout = IO::Memory.new
  spawn { Burl::CLI.run(["serve", path, "--port=0", "--print-code"], stdout, IO::Memory.new) }
  deadline = Time.instant + 20.seconds
  # A serve shows no code until it is asked for one.
  until Burl::CLI.run(["code", path], IO::Memory.new, IO::Memory.new) == 0 && stdout.to_s =~ /^code \d{6} /m
    raise "serve printed no code; printed:\n#{stdout}" if Time.instant > deadline
    sleep 20.milliseconds
  end
  url = stdout.to_s.match!(%r{ on (http://\S+)$}m)[1]
  yield url, stdout
end

# What /host carries now, asked with the last code printed.
private def sst_identity(url : String, stdout : IO::Memory) : Burl::Serve::Client::Identity
  Burl::Serve::Client.identify(url, stdout.to_s.scan(/^code (\d{6}) /m).last[1])
end

private def sst_statement_files : Array(String)
  Dir.glob(File.join(Burl::Paths.config_dir, "serve_host_statement_*"))
end

describe "burl-backend serve and home's statement for its host key (plan 2622, HK7 S1)" do
  it "carries the statement stored for the root this file reads" do
    sst_env do |base|
      home = sst_signer("nixos")
      sent = Burl::Serve::HostStatement.load(home, Burl::Serve::HostKey.load.pair)
      sst_serve(base, home.root) do |url, stdout|
        identity = sst_identity(url, stdout)
        identity.statement.should eq(sent)
        stdout.to_s.should_not contain("not signed yet")
        Burl::Serve::HostStatement.verify?(home.root, identity.public_key.not_nil!, identity.statement.not_nil!).should be_true
      end
    end
  end

  it "carries one stored while it runs, from the next /host on" do
    sst_env do |base|
      home = sst_signer("nixos")
      sst_serve(base, home.root) do |url, stdout|
        sst_identity(url, stdout).statement.should be_nil
        sent = Burl::Serve::HostStatement.load(home, Burl::Serve::HostKey.load.pair)
        sst_identity(url, stdout).statement.should eq(sent)
      end
    end
  end

  it "carries none, and signs and stores none, when none is stored" do
    sst_env do |base|
      sst_serve(base, sst_signer("nixos").root) do |url, stdout|
        sst_identity(url, stdout).statement.should be_nil
        sst_statement_files.should be_empty
        stdout.to_s.lines.should contain("This computer's key is not signed yet. Paired phones and computers cannot sync until it is. " \
                                         "Run burl-backend sign-key #{File.join(base, "n.burl")} to sign it.")
      end
    end
  end

  it "carries none when the one stored is another root's" do
    sst_env do |base|
      home, other = sst_signer("nixos"), sst_signer("other")
      pair = Burl::Serve::HostKey.load.pair
      Burl::Serve::HostStatement.load(other, pair)
      # And one of the other root's under this root's own file name.
      Burl::Serve::HostStatement.load(other, pair, Burl::Serve::HostStatement.path(home.root.fingerprint))
      sst_serve(base, home.root) { |url, stdout| sst_identity(url, stdout).statement.should be_nil }
    end
  end

  it "carries none when the one stored is for another host key" do
    sst_env do |base|
      home = sst_signer("nixos")
      Burl::Serve::HostKey.load
      Burl::Serve::HostStatement.load(home, Burl::Serve::HostKeyPair.generate)
      sst_serve(base, home.root) { |url, stdout| sst_identity(url, stdout).statement.should be_nil }
    end
  end

  it "carries none for a file with identity off" do
    sst_env do |base|
      Burl::Serve::HostStatement.load(sst_signer("nixos"), Burl::Serve::HostKey.load.pair)
      sst_serve(base, nil) { |url, stdout| sst_identity(url, stdout).statement.should be_nil }
    end
  end
end
