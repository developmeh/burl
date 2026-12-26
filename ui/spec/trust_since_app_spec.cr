require "./spec_helper"
require "../src/burl_ui/*"

# REVIEW 3080: a trust level that changed since Identity was last opened is
# said in the footer when the window opens the notebook, and again when
# identity rows land while it is open. This machine's key is a fresh
# ssh-keygen key with no passphrase in a throwaway HOME; studio-mac and the
# people sign with raw keys. Helpers are prefixed `tsa`, since every ui spec
# shares one binary.

class Burl::UI::App
  def tsa_refresh! : Nil
    refresh_seen!
    @jobs.drain
  end

  def tsa_refresh_only! : Nil
    refresh_seen!
  end

  def tsa_status : String
    @link_status.to_s
  end

  def tsa_quiet! : Nil
    @link_status = nil
  end

  def tsa_since : Array(String)
    trust_since.map(&.row_text)
  end

  def tsa_hold! : Nil
    @jobs.hold(TRUST_SINCE_JOB)
  end

  def tsa_release! : Nil
    @jobs.release(TRUST_SINCE_JOB)
    @jobs.drain
  end

  def tsa_busy? : Bool
    @jobs.busy?(TRUST_SINCE_JOB)
  end

  # A read of `db` lands, asked at a stamp of its own.
  def tsa_land!(db : Burl::Database, read : Array(Burl::Identity::TrustChanges::Change)?) : Nil
    trust_since_landed!(db, "a stamp no file has", read)
  end
end

private class TsaKey
  include Burl::Identity::Signs

  getter root : Burl::Identity::Root

  def initialize(name : String)
    @key = OpenSSL::PKey::Ed25519.generate
    public_key = @key.raw_public_key
    @root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, name, "/nonexistent/#{name}")
  end

  def fingerprint : String
    @root.fingerprint
  end

  def short : String
    Burl::Identity::TrustChanges.short_key(fingerprint)
  end

  def sign(statement : Bytes) : Bytes
    @key.sign(Burl::Identity.signed_data(statement))
  end
end

private def tsa_tool(name : String) : String
  Process.find_executable(name) || raise "#{name} is not on PATH; these specs need OpenSSH's ssh-keygen"
end

# A notebook file with lenovo's key for it (none with `keyed` false),
# linked with studio-mac. Yields the notebook, its notes, lenovo's root
# and studio-mac.
private def tsa_notebook(keyed : Bool = true, &)
  dir = File.tempname("burl-trust-since")
  Dir.mkdir_p(File.join(dir, ".ssh"), 0o700)
  key_path = File.join(dir, ".ssh", "burl_ed25519")
  Process.run(tsa_tool("ssh-keygen"), ["-q", "-t", "ed25519", "-N", "", "-C", "lenovo", "-f", key_path],
    env: {"HOME" => dir} of String => String?)
  public_key, _ = Burl::Identity::Trust.parse_key_line(File.read("#{key_path}.pub"))
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, "lenovo", key_path)
  names = {"HOME", "BURL_UI_SETTINGS", "SSH_AUTH_SOCK", "XDG_STATE_HOME"}
  saved = names.to_a.to_h { |name| {name, ENV[name]?} }
  saved_identity, saved_process = Burl::Attribution.identity, Burl::Attribution.process
  ENV["HOME"] = dir
  ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
  ENV["XDG_STATE_HOME"] = File.join(dir, "state")
  ENV.delete("SSH_AUTH_SOCK")
  store = Burl::Identity::Store.new(File.join(dir, "config"), nil)
  Burl::Attribution.identity = store
  Burl::Attribution.process = Burl::Attribution.person("ui")
  Burl::UI::TrustSinceReads.on = true
  begin
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Welcome", body: "Start here.")
      studio = TsaKey.new("studio-mac")
      store.update! { |config| config.global = root }
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, studio.root) }
      Burl::Identity::Link.sign_half!(db.db, store.signer(root), studio.fingerprint)
      Burl::Identity::Link.sign_half!(db.db, studio, root.fingerprint)
      store.update! { |config| config.global = nil } unless keyed
      db.save
      yield db, notes, root, studio
    end
  ensure
    Burl::Attribution.identity, Burl::Attribution.process = saved_identity, saved_process
    Burl::UI::TrustSinceReads.on = false
    saved.each { |k, v| v ? (ENV[k] = v) : ENV.delete(k) }
    FileUtils.rm_rf(dir)
  end
end

private def tsa_trust(db : Burl::Database, signer : TsaKey, subject : TsaKey, level : String) : Nil
  Burl::Identity::Trust.record!(db.db, signer, subject.fingerprint, level,
    key: subject.root.public_key, name: subject.root.name)
end

private def tsa_kept_files : Array(String)
  folder = File.join(ENV["XDG_STATE_HOME"], "burl", "trust-seen")
  Dir.exists?(folder) ? Dir.children(folder) : [] of String
end

private def tsa_change(name : String, quoted : Bool, before : String?, after : String?,
                       agent : Bool = false) : Burl::Identity::TrustChanges::Change
  Burl::Identity::TrustChanges::Change.new(name, "wn3N...HHg", quoted, agent, before, after, "galaxy-s24")
end

describe "the footer's line for trust changed since the last look (REVIEW 3080)" do
  it "names one change in the sync line's words, and counts more than one" do
    footer = Burl::UI::Footer
    footer.trust_since([tsa_change("Dana", true, nil, "trusted")]).should eq(
      %(Trust changed since you last looked: "Dana" wn3N...HHg trusted by galaxy-s24. See Identity.))
    footer.trust_since([tsa_change("Dana", true, nil, "trusted")], named: false).should eq(
      "Trust changed since you last looked: wn3N...HHg trusted by galaxy-s24. See Identity.")
    footer.trust_since([tsa_change("Sam", false, "verified", "trusted")]).should eq(
      "Trust changed since you last looked: Sam raised to trusted by galaxy-s24. See Identity.")
    footer.trust_since([tsa_change("Jo", false, "trusted", "verified")]).should eq(
      "Trust changed since you last looked: Jo lowered to verified by galaxy-s24. See Identity.")
    three = [tsa_change("Dana", true, nil, "trusted"), tsa_change("Jo", false, "trusted", "verified"),
             tsa_change("Cy", false, "trusted", nil)]
    footer.trust_since(three).should eq("Trust changed since you last looked: 3 people. See Identity.")
    footer.trust_since(three, named: false).should eq(footer.trust_since(three))
    with_agent = [three[0], tsa_change("lane-a", false, nil, "guidance", agent: true)]
    footer.trust_since(with_agent).should eq("Trust changed since you last looked: 2 changes. See Identity.")
  end

  it "says nothing the first time the notebook is opened, and keeps what stands" do
    tsa_notebook do |db, notes, _root, studio|
      tsa_trust(db, studio, TsaKey.new("Dana"), "trusted")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      app.tsa_since.should be_empty
      app.tsa_status.should_not contain("Trust changed")
      tsa_kept_files.size.should eq(1)
    end
  end

  it "says a change that lands while the window is open, once, and again when the notebook is opened again" do
    tsa_notebook do |db, notes, _root, studio|
      dana = TsaKey.new("Dana")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, dana, "trusted")
      app.tsa_refresh!
      line = %(Trust changed since you last looked: "Dana" #{dana.short} trusted by studio-mac. See Identity.)
      app.tsa_status.should eq(line)
      app.tsa_since.should eq([%("Dana" #{dana.short}: trusted by studio-mac)])

      # Nothing landed since: the line is not said again in this opening.
      app.tsa_quiet!
      app.tsa_refresh!
      app.tsa_status.should eq("")
      app.tsa_since.size.should eq(1)

      again = Burl::UI::App.new(notes, db)
      again.tsa_refresh!
      again.tsa_status.should eq(line)
    end
  end

  it "counts a person removed since the look" do
    tsa_notebook do |db, notes, _root, studio|
      dana = TsaKey.new("Dana")
      tsa_trust(db, studio, dana, "trusted")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, dana, "none")
      app.tsa_refresh!
      app.tsa_status.should eq("Trust changed since you last looked: Dana removed by studio-mac. See Identity.")
    end
  end

  it "reads nothing and keeps nothing with no key for the notebook" do
    tsa_notebook(keyed: false) do |db, notes, _root, studio|
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, TsaKey.new("Dana"), "trusted")
      app.tsa_refresh!
      app.tsa_since.should be_empty
      app.tsa_status.should_not contain("Trust changed")
      tsa_kept_files.should be_empty
    end
  end

  it "has one read out at a time, and asks again when rows landed while it was out" do
    tsa_notebook do |db, notes, _root, studio|
      dana, erin = TsaKey.new("Dana"), TsaKey.new("Erin")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      next if db.in_memory?
      app.tsa_hold!
      tsa_trust(db, studio, dana, "trusted")
      app.tsa_refresh_only!
      app.tsa_busy?.should be_true
      tsa_trust(db, studio, erin, "trusted")
      app.tsa_refresh_only!
      app.tsa_since.should be_empty
      app.tsa_release!
      app.tsa_since.size.should eq(2)
      app.tsa_status.should eq("Trust changed since you last looked: 2 people. See Identity.")
    end
  end

  it "drops a read that lands for a notebook that is no longer the open one, and keeps the list when a read failed" do
    tsa_notebook do |db, notes, _root, studio|
      dana = TsaKey.new("Dana")
      app = Burl::UI::App.new(notes, db)
      app.tsa_refresh!
      tsa_trust(db, studio, dana, "trusted")
      app.tsa_refresh!
      app.tsa_since.size.should eq(1)
      app.tsa_land!(db, nil)
      app.tsa_since.size.should eq(1)
      with_test_db do |other|
        app.tsa_land!(other, [] of Burl::Identity::TrustChanges::Change)
        app.tsa_since.size.should eq(1)
      end
    end
  end
end
