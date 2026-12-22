require "./spec_helper"
require "../src/burl_ui/*"

# Plan 2622, HK6d (FRAMES -- HK6, frames F6b and F6c; Paul, 2026-12-20).
# Pull and Send show the computer that answered by its new key, "v2:...",
# when it offers one. Pull's host line shows its verdict whole. A row in
# the list that shows a new key is held to that key when it is picked.
# Against a real host in this process, its config folder a scratch one.
#
# Helpers prefixed `hks_`: every UI spec compiles into one binary.
class Burl::UI::App
  def hks_fields!(url : String, code : String) : Nil
    @mode = Mode::Serve
    @pull_url_field.set(url)
    @pull_code_field.set(code)
  end

  def hks_pull_check! : Nil
    pull_check!
  end

  def hks_pull_fingerprint : String?
    @pull_fingerprint
  end

  def hks_pull_verdict : String?
    @pull_verdict
  end

  def hks_pull_stage : String
    @pull_stage
  end

  def hks_pull_error : String?
    @pull_error
  end

  def hks_send_fingerprint : String?
    @send_fingerprint
  end

  def hks_send_stage : String
    @send_stage
  end

  def hks_send_verdict : String?
    @send_verdict
  end

  def hks_send_error : String?
    @send_error
  end

  def hks_own_new_fingerprint : String?
    own_new_host_fingerprint
  end

  # The Serve panel's list holds one row at `url`'s address, with the old
  # key `old` and the new key `new`.
  def hks_listed!(url : String, old : String?, new : String?) : Nil
    at = URI.parse(url)
    row = Burl::Discovery::Listing::Row.new("nixos", "nixos", at.host.not_nil!, at.port.not_nil!.to_u16,
      Burl::Discovery::Listing::Sources::Lan, old, new_fingerprint: new)
    use_discovery_source!(Burl::Discovery::FakeListing.new(Burl::Discovery::Listing::Snapshot.new(
      Burl::Discovery::Listing::State::Listed, [row], taken_at: Time.utc)))
  end
end

# Home serving a notebook with one note, and a fork of that note open in
# an App, as a person's second machine holds it. No pin or recent host
# reaches the real config folder. Yields the app, the host, its gate and
# the scratch folder burl's own files are in.
private def hks_home_and_app(&)
  base = File.tempname("burl-hks-config")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = base
  begin
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      plan = notes.create(nil, "Plan", body: "plan line")
      home.save
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: true)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        with_test_dir do |dir|
          fork_path = File.join(dir, "fork-a-note.burl")
          Burl::Fork.write!(home, plan.id, fork_path)
          fork = Burl::Database.open(fork_path)
          begin
            app = Burl::UI::App.new(Burl::Notes.new(fork.db), fork)
            app.action_failure_io = IO::Memory.new
            yield app, host, gate, File.join(base, "burl")
          ensure
            fork.close
          end
        end
      ensure
        host.close
      end
    end
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(base)
  end
end

# Eight pixels a character, so 420 holds 52 characters: "host " and a v2
# fingerprint are 51.
private def hks_lines(app : Burl::UI::App, fingerprint : String, per_character : Int32 = 8) : Array(String)
  app.pull_host_lines(fingerprint, 420) { |text| text.size * per_character }
end

describe "the Serve panel's Pull and Send, at a computer that offers a new key (plan 2622, HK6d)" do
  it "shows Pull's host by its new key, new at the first pull and pinned at the next" do
    hks_home_and_app do |app, host, gate, _folder|
      shown = host.host_key.pair.fingerprint
      app.hks_fields!(host.base_url, gate.code)
      app.hks_pull_check!
      app.hks_pull_error.should be_nil
      app.hks_pull_stage.should eq("related")
      app.hks_pull_fingerprint.should eq(shown)
      app.hks_pull_verdict.should eq("new; pinned now")
      hks_lines(app, shown).should eq(["host #{shown}", "(new; pinned now)"])

      app.hks_pull_check!
      app.hks_pull_error.should be_nil
      app.hks_pull_fingerprint.should eq(shown)
      app.hks_pull_verdict.should eq("pinned")
      hks_lines(app, shown).should eq(["host #{shown}", "(pinned)"])
    end
  end

  it "shows Send's host by its new key" do
    hks_home_and_app do |app, host, gate, _folder|
      app.hks_fields!(host.base_url, gate.code)
      app.send_check!
      app.hks_send_error.should be_nil
      app.hks_send_stage.should eq("related")
      app.hks_send_fingerprint.should eq(host.host_key.pair.fingerprint)
    end
  end

  # Ruling 10: the verdict was cut to "(.." after two lines whenever
  # "host" and the fingerprint did not share one.
  it "keeps Pull's verdict whole when the fingerprint takes a line to itself" do
    hks_home_and_app do |app, host, gate, _folder|
      shown = host.host_key.pair.fingerprint
      app.hks_fields!(host.base_url, gate.code)
      app.hks_pull_check!
      # Nine pixels a character: "host " and the fingerprint are 459.
      hks_lines(app, shown, 9).should eq(["host", shown, "(new; pinned now)"])
    end
  end

  it "stops Pull and Send, and pins nothing, when a picked row shows a new key the computer does not offer" do
    hks_home_and_app do |app, host, gate, folder|
      app.hks_fields!(host.base_url, gate.code)
      app.hks_listed!(host.base_url, host.host_key.fingerprint, Burl::Serve::HostKeyPair.generate.fingerprint)
      app.hks_pull_check!
      app.hks_pull_error.should eq("#{host.base_url} is not nixos. Nothing was fetched.")
      app.hks_pull_stage.should eq("ask")
      app.hks_pull_fingerprint.should be_nil
      app.send_check!
      app.hks_send_error.should eq("#{host.base_url} is not nixos. Nothing was sent.")
      app.hks_send_stage.should eq("ask")
      File.exists?(File.join(folder, "known_hosts")).should be_false
      File.exists?(File.join(folder, "known_host_keys")).should be_false
    end
  end

  it "control: goes on when a picked row shows the new key the computer offers" do
    hks_home_and_app do |app, host, gate, _folder|
      app.hks_fields!(host.base_url, gate.code)
      app.hks_listed!(host.base_url, host.host_key.fingerprint, host.host_key.pair.fingerprint)
      app.hks_pull_check!
      app.hks_pull_error.should be_nil
      app.hks_pull_stage.should eq("related")
      app.hks_pull_fingerprint.should eq(host.host_key.pair.fingerprint)
      app.send_check!
      app.hks_send_error.should be_nil
      app.hks_send_stage.should eq("related")
    end
  end

  # The recent list shows the key that is pinned. From before an update that
  # is an old one, which the computer sends no more.
  it "meets a computer again by code where a row has only its old key, and says that its new key is kept" do
    {true, false}.each do |pull_first|
      hks_home_and_app do |app, host, gate, _folder|
        Burl::Serve::KnownHosts.pin!("127.0.0.1", host.host_key.fingerprint)
        name = Burl::Serve::Client.identify(host.base_url, gate.code).name || fail "no home name"
        app.hks_fields!(host.base_url, gate.code)
        app.hks_listed!(host.base_url, host.host_key.fingerprint, nil)
        if pull_first
          app.hks_pull_check!
          app.hks_pull_error.should be_nil
          app.hks_pull_stage.should eq("related")
          app.hks_pull_verdict.should eq(Burl::Serve::Client.new_key_line(name))
        end
        app.send_check!
        app.hks_send_error.should be_nil
        app.hks_send_stage.should eq("related")
        app.hks_send_verdict.should eq(pull_first ? "pinned" : Burl::Serve::Client.new_key_line(name))
        Burl::Serve::KnownHosts.fingerprint_for("127.0.0.1").should eq(host.host_key.pair.fingerprint)
      end
    end
  end

  it "keeps nothing and goes no further from such a row with a wrong code" do
    hks_home_and_app do |app, host, gate, folder|
      Burl::Serve::KnownHosts.pin!("127.0.0.1", host.host_key.fingerprint)
      before = File.read(File.join(folder, "known_hosts"))
      app.hks_fields!(host.base_url, gate.code == "000000" ? "000001" : "000000")
      app.hks_listed!(host.base_url, host.host_key.fingerprint, nil)
      app.hks_pull_check!
      app.hks_pull_error.should_not be_nil
      app.hks_pull_stage.should eq("ask")
      app.send_check!
      app.hks_send_error.should_not be_nil
      app.hks_send_stage.should eq("ask")
      File.read(File.join(folder, "known_hosts")).should eq(before)
      File.exists?(File.join(folder, "known_host_keys")).should be_false
    end
  end

  it "still compares the new key that is kept where a row has only an old one" do
    {true, false}.each do |with_line|
      hks_home_and_app do |app, host, gate, folder|
        old, kept = Burl::Serve::HostKey.generate, Burl::Serve::HostKeyPair.generate
        Burl::Serve::KnownHosts.pin!("127.0.0.1", with_line ? old.fingerprint : kept.fingerprint)
        met = Burl::Serve::Client::Identity.new(old.key, old.fingerprint, "nixos", nil, kept.public_key)
        Burl::Serve::KnownHostKeys.meet!(host.base_url, met, [] of Burl::Identity::Root) if with_line
        Burl::Serve::KnownHostKeys.entry_for("127.0.0.1").nil?.should eq(!with_line)
        before = File.read(File.join(folder, "known_hosts"))
        app.hks_fields!(host.base_url, gate.code)
        app.hks_listed!(host.base_url, old.fingerprint, nil)
        app.hks_pull_check!
        app.hks_pull_error.to_s.should contain("changed: kept #{kept.fingerprint}, offered #{host.host_key.pair.fingerprint}")
        app.hks_pull_stage.should eq("ask")
        app.send_check!
        app.hks_send_error.should_not be_nil
        app.hks_send_stage.should eq("ask")
        File.read(File.join(folder, "known_hosts")).should eq(before)
      end
    end
  end

  # This machine's own row is hidden by its key pair too, which its
  # announcement names. Read, never minted, as its old key is.
  it "reads this machine's key pair fingerprint for the list, and mints none" do
    previous = ENV["XDG_CONFIG_HOME"]?
    with_test_dir do |config|
      ENV["XDG_CONFIG_HOME"] = config
      begin
        with_test_db do |db|
          app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
          app.hks_own_new_fingerprint.should be_nil
          File.exists?(Burl::Serve::HostKeyPair.path).should be_false
          key = Burl::Serve::HostKey.load
          app.hks_own_new_fingerprint.should eq(key.pair.fingerprint)
        end
      ensure
        previous ? (ENV["XDG_CONFIG_HOME"] = previous) : ENV.delete("XDG_CONFIG_HOME")
      end
    end
  end

  # The trusted tag compares a row's old key with the paired computer's.
  it "keeps the old key on a row that shows a new one, for the trusted tag" do
    row = Burl::Discovery::Listing::Row.new("nixos", "nixos", "10.0.0.2", 7373_u16,
      Burl::Discovery::Listing::Sources::Lan, "SHA256:ab12" + "A" * 39, new_fingerprint: "v2:T4kW" + "n" * 39)
    row.fingerprint.should eq("SHA256:ab12" + "A" * 39)
    row.shown_fingerprint.should eq("v2:T4kW" + "n" * 39)
  end
end
