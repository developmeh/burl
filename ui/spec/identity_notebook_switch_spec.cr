require "./spec_helper"
require "../src/burl_ui/*"

# Settings > Identity across a change of notebook. Two notebooks signed
# with the same key at home, each built here with the same number of rows
# in every identity table, so only the rows themselves tell them apart.
# What the dialog lists, and what a press in it writes, is the open
# notebook's. Helpers are prefixed `ins`, since every ui spec shares one
# binary.

class Burl::UI::App
  def ins_run(step : String) : Nil
    run_script(step)
  end

  def ins_act(name : String) : Nil
    @actions[name].call
  end

  def ins_db : Burl::Database
    @db
  end

  def ins_mode : Mode
    @mode
  end

  # A pairing in the typing stage, its request made to the burl at `url`
  # and not yet allowed here.
  def ins_typer_at!(url : String) : Nil
    run_script("person-pin:typer")
    @person_url = url
  end
end

private record InsHome, dir : String, store : Burl::Identity::Store, root : Burl::Identity::Root do
  def signer : Burl::Identity::Signs
    store.signer(root)
  end

  def level(db : Burl::Database, fingerprint : String) : String?
    Burl::Identity::Trust.level_of(db.db, fingerprint, root.fingerprint)
  end
end

private def ins_tool(name : String) : String
  Process.find_executable(name) || raise "#{name} is not on PATH; these specs need OpenSSH's ssh-keygen"
end

# This computer's key: a fresh one with no passphrase in a throwaway HOME,
# so it signs from its file and no agent is needed.
private def with_ins_home(&)
  dir = File.tempname("burl-ins")
  Dir.mkdir_p(File.join(dir, ".ssh"), 0o700)
  key_path = File.join(dir, ".ssh", "id_ed25519")
  Process.run(ins_tool("ssh-keygen"), ["-q", "-t", "ed25519", "-N", "", "-C", "lenovo", "-f", key_path],
    env: {"HOME" => dir} of String => String?)
  public_key, _ = Burl::Identity::Trust.parse_key_line(File.read("#{key_path}.pub"))
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, "lenovo", key_path)
  saved = {"HOME" => ENV["HOME"]?, "BURL_UI_SETTINGS" => ENV["BURL_UI_SETTINGS"]?, "SSH_AUTH_SOCK" => ENV["SSH_AUTH_SOCK"]?}
  saved_identity, saved_process = Burl::Attribution.identity, Burl::Attribution.process
  ENV["HOME"] = dir
  ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
  ENV.delete("SSH_AUTH_SOCK")
  store = Burl::Identity::Store.new(File.join(dir, "config"), nil)
  store.update! { |config| config.global = root }
  Burl::Attribution.identity = store
  Burl::Attribution.process = Burl::Attribution.person("ui")
  begin
    yield InsHome.new(dir, store, root)
  ensure
    Burl::Attribution.identity, Burl::Attribution.process = saved_identity, saved_process
    saved.each { |k, v| v ? (ENV[k] = v) : ENV.delete(k) }
    Burl::UI::PersonPairing.unforce!
    Burl::UI::TrustedShaders.unforce!
    FileUtils.rm_rf(dir)
  end
end

# A notebook file under `home`, with what the block writes into it, closed.
private def ins_notebook(home : InsHome, name : String, &) : String
  path = File.join(home.dir, "#{name}.burl")
  db = Burl::Database.create(path)
  begin
    Burl::Notes.new(db.db).create(nil, "Welcome", body: "Start here.")
    yield db
    db.save
  ensure
    db.close
  end
  path
end

# The window on `first`. The handle it holds at the end is closed here:
# opening another notebook closes the one before.
private def with_ins_app(first : String, &)
  db = Burl::Database.open(first)
  app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
  begin
    yield app
  ensure
    held = app.ins_db
    held.close
    LeakGuard.deleted(held.path)
  end
end

# Opens `path` as the system's hand-over of a notebook does, and the
# dialog again, as a person would to look at it.
private def ins_open!(app : Burl::UI::App, path : String) : Nil
  app.open_database!(path)
  app.ins_db.path.should eq(path)
end

private def ins_key(name : String) : {String, Bytes}
  key = Burl::UI::App.scenario_person_key(name).raw_public_key
  {Burl::Identity.fingerprint(key), key}
end

# A computer made from its name, signing with its own key.
private def ins_machine(name : String) : Burl::Identity::DeviceSigner
  key = Burl::UI::App.scenario_person_key(name)
  public_key = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, name, "")
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

# Both halves of a link between this computer and the one named.
private def ins_link!(db : Burl::Database, home : InsHome, name : String) : Nil
  other = ins_machine(name)
  Burl::WriteTransaction.open(db.db) { |tx| Burl::Identity.record_root!(tx, other.root) }
  Burl::Identity::Link.sign_half!(db.db, home.signer, other.root.fingerprint)
  Burl::Identity::Link.sign_half!(db.db, other, home.root.fingerprint)
end

private def ins_trust!(db : Burl::Database, home : InsHome, name : String, *levels : String) : Nil
  fingerprint, key = ins_key(name)
  levels.each_with_index do |level, i|
    i.zero? ? Burl::Identity::Trust.record!(db.db, home.signer, fingerprint, level, key, name) : Burl::Identity::Trust.record!(db.db, home.signer, fingerprint, level)
  end
end

# An assistant's key this computer certified. Answers its fingerprint.
private def ins_assistant!(db : Burl::Database, home : InsHome, name : String) : String
  db.db.using_connection do |conn|
    signer = Burl::Identity::Alias.prepare!(conn, home.store, Burl::Attribution.file_of(conn), name) || raise "ins: identity is off"
    signer.root.fingerprint
  end
end

private def ins_key_row!(db : Burl::Database, fingerprint : String, key : Bytes, name : String) : Nil
  Burl::WriteTransaction.open(db.db) do |tx|
    tx.exec("INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, ?, 'root')", fingerprint, key, name)
  end
end

# The key step's first choice, a new key for burl, which takes a passphrase.
private def ins_to_new_key!(app : Burl::UI::App) : Nil
  app.identity_options[0].kind.should eq(:make)
  app.identity_options.size.times do
    break if app.identity_focused_field
    app.ins_act("identity-choose-prev")
  end
  app.identity_focused_field.should_not be_nil
end

# Another burl at an address on this computer, as a pairing's other side:
# one that ends every connection at once, or one that takes it and never
# answers. Yields its address.
private def ins_peer(silent : Bool, &)
  server = TCPServer.new("127.0.0.1", 0)
  held = [] of TCPSocket
  spawn do
    while client = server.accept?
      if silent
        held << client
      else
        client.linger = 0
        client.close
      end
    end
  end
  begin
    yield "http://127.0.0.1:#{server.local_address.port}"
  ensure
    server.close
    held.each(&.close)
  end
end

private def ins_stamp(path : String) : String
  db = Burl::Database.open(path)
  begin
    Burl::Identity::TrustSeen.stamp(db.db)
  ensure
    db.close
  end
end

describe "Settings > Identity after another notebook is opened" do
  it "writes no level for a person listed from the notebook open before" do
    with_ins_home do |home|
      dana, _ = ins_key("dana-mbp")
      first = ins_notebook(home, "first") { |db| ins_trust!(db, home, "dana-mbp", "trusted", "verified") }
      second = ins_notebook(home, "second") { |db| ins_trust!(db, home, "dana-mbp", "verified", "none") }
      ins_stamp(second).should eq(ins_stamp(first))
      with_ins_app(first) do |app|
        app.ins_run("identity-machines")
        app.trust_people.map { |p| {p.name, p.level} }.should eq([{"dana-mbp", "verified"}])
        ins_open!(app, second)
        home.level(app.ins_db, dana).should be_nil
        app.ins_run("identity-machines")
        # The press on Trust..., on each row the dialog lists as verified.
        app.trust_people.select { |p| p.level == "verified" }.each { |p| app.trust_raise!(p.fingerprint) }
        home.level(app.ins_db, dana).should be_nil
        app.trust_people.should be_empty
      end
    end
  end

  it "does not raise a level that is no longer the one the row showed" do
    with_ins_home do |home|
      dana, _ = ins_key("dana-mbp")
      first = ins_notebook(home, "first") { |db| ins_trust!(db, home, "dana-mbp", "verified") }
      with_ins_app(first) do |app|
        app.ins_run("identity-machines")
        app.trust_people.map(&.level).should eq(["verified"])
        # Removed by a write the list has not been read after.
        Burl::Identity::Trust.record!(app.ins_db.db, home.signer, dana, "none")
        app.trust_raise!(dana)
        home.level(app.ins_db, dana).should be_nil
        app.trust_people.should be_empty
      end
    end
  end

  it "lists the open notebook's linked computers, and counts them for Settings" do
    with_ins_home do |home|
      first = ins_notebook(home, "first") { |db| ins_link!(db, home, "Mac") }
      second = ins_notebook(home, "second") { |db| ins_link!(db, home, "Desk") }
      ins_stamp(second).should eq(ins_stamp(first))
      with_ins_app(first) do |app|
        app.ins_run("identity-machines")
        app.link_listed.map(&.name).should eq(["Mac"])
        app.linked_count.should eq(1)
        ins_open!(app, second)
        # What the pairing page's "Admitted without a code" and the
        # Settings row read, before the dialog is opened again.
        app.link_machines.select(&.state.linked?).map(&.name).should eq(["Desk"])
        app.linked_count.should eq(1)
        app.ins_run("identity-machines")
        app.link_listed.map(&.name).should eq(["Desk"])
      end
    end
  end

  it "lists the open notebook's assistants' keys and their ticks" do
    with_ins_home do |home|
      first = ins_notebook(home, "first") do |db|
        claude = ins_assistant!(db, home, "claude")
        Burl::Identity::Trust.record!(db.db, home.signer, claude, "guidance")
      end
      codex = ""
      second = ins_notebook(home, "second") do |db|
        codex = ins_assistant!(db, home, "codex")
        Burl::Identity::Trust.record!(db.db, home.signer, codex, "none")
      end
      ins_stamp(second).should eq(ins_stamp(first))
      with_ins_app(first) do |app|
        app.ins_run("identity-machines")
        app.link_aliases.map(&.name).should eq(["claude"])
        app.alias_ticked?(app.link_aliases[0].fingerprint).should be_true
        ins_open!(app, second)
        app.ins_run("identity-machines")
        app.link_aliases.map(&.name).should eq(["codex"])
        app.alias_ticked?(codex).should be_false
      end
    end
  end

  it "lists the open notebook's people" do
    with_ins_home do |home|
      first = ins_notebook(home, "first") { |db| ins_trust!(db, home, "dana-mbp", "trusted") }
      second = ins_notebook(home, "second") { |db| ins_trust!(db, home, "lee-mbp", "trusted") }
      ins_stamp(second).should eq(ins_stamp(first))
      with_ins_app(first) do |app|
        app.ins_run("identity-machines")
        app.trust_people.map(&.name).should eq(["dana-mbp"])
        ins_open!(app, second)
        app.ins_run("identity-machines")
        app.trust_people.map(&.name).should eq(["lee-mbp"])
      end
    end
  end

  it "answers a press on an assistant's tick that the open notebook has no such assistant for, and writes nothing" do
    with_ins_home do |home|
      claude, claude_key = "", Bytes.empty
      first = ins_notebook(home, "first") do |db|
        claude = ins_assistant!(db, home, "claude")
        claude_key = db.db.query_one("SELECT public_key FROM identity_keys WHERE fingerprint = ?", claude, as: Bytes)
        ins_key_row!(db, *ins_key("filler"), "filler")
      end
      second = ins_notebook(home, "second") do |db|
        ins_assistant!(db, home, "codex")
        # The same key, held here as a person's and at no level.
        ins_key_row!(db, claude, claude_key, "claude")
      end
      ins_stamp(second).should eq(ins_stamp(first))
      with_ins_app(first) do |app|
        app.ins_run("identity-machines")
        app.link_aliases.map(&.name).should eq(["claude"])
        app.alias_ticked?(claude).should be_false
        ins_open!(app, second)
        app.ins_run("identity-machines")
        app.toggle_alias_guidance!(claude)
        home.level(app.ins_db, claude).should be_nil
        app.link_aliases.map(&.name).should eq(["codex"])
      end
    end
  end

  it "does not finish in the open notebook an add begun in the one before" do
    with_ins_home do |home|
      sam, _ = ins_key("sam-mbp")
      first = ins_notebook(home, "first") { |_db| }
      second = ins_notebook(home, "second") { |_db| }
      with_ins_app(first) do |app|
        app.ins_run("identity-machines")
        app.ins_run("trust-paste:sam-mbp")
        app.ins_act("identity-trust-level-trusted")
        app.trust_add_ready?.should be_true
        ins_open!(app, second)
        app.trust_overlay_open?.should be_false
        app.ins_act("identity-trust-add-confirm")
        home.level(app.ins_db, sam).should be_nil
        app.trust_people.should be_empty
      end
    end
  end

  it "does not finish in the open notebook a removal begun in the one before" do
    with_ins_home do |home|
      dana, _ = ins_key("dana-mbp")
      first = ins_notebook(home, "first") { |db| ins_trust!(db, home, "dana-mbp", "trusted") }
      second = ins_notebook(home, "second") { |db| ins_trust!(db, home, "dana-mbp", "trusted") }
      with_ins_app(first) do |app|
        app.ins_run("identity-machines")
        app.ins_run("trust-remove:0")
        app.trust_overlay_open?.should be_true
        ins_open!(app, second)
        app.trust_overlay_open?.should be_false
        app.ins_act("identity-trust-keep-verified")
        home.level(app.ins_db, dana).should eq("trusted")
        app.ins_act("identity-trust-remove-confirm")
        home.level(app.ins_db, dana).should eq("trusted")
      end
    end
  end

  it "does not end in the open notebook a key whose end was begun in the one before" do
    with_ins_home do |home|
      mac = ins_machine("Mac").root.fingerprint
      first = ins_notebook(home, "first") { |db| ins_link!(db, home, "Mac") }
      second = ins_notebook(home, "second") { |db| ins_link!(db, home, "Mac") }
      with_ins_app(first) do |app|
        app.ins_run("identity-machines")
        app.ins_run("revoke-machine:0")
        app.revoke_open?.should be_true
        ins_open!(app, second)
        app.revoke_open?.should be_false
        app.ins_run("identity-machines")
        app.revoke_open?.should be_false
        app.ins_act("identity-revoke-confirm")
        Burl::Identity::Link.ended_by(app.ins_db.db, mac).should be_nil
        app.link_listed.map { |m| {m.name, m.state.linked?} }.should eq([{"Mac", true}])
      end
    end
  end

  it "ends a pairing at a change of notebook without waiting for the other burl, whatever it answers" do
    with_ins_home do |home|
      first = ins_notebook(home, "first") { |_db| }
      second = ins_notebook(home, "second") { |_db| }
      third = ins_notebook(home, "third") { |_db| }
      with_ins_app(first) do |app|
        {false => second, true => third}.each do |silent, path|
          ins_peer(silent) do |url|
            app.ins_run("identity-machines")
            app.ins_typer_at!(url)
            app.person_stage.typer?.should be_true
            took = Time.measure { ins_open!(app, path) }
            took.should be < 2.seconds
            app.person_stage.none?.should be_true
            app.trust_overlay_open?.should be_false
          end
        end
      end
    end
  end

  it "holds no passphrase once another notebook is opened, typed or of a key just made" do
    with_ins_home do |home|
      first = ins_notebook(home, "first") { |_db| }
      second = ins_notebook(home, "second") { |_db| }
      third = ins_notebook(home, "third") { |_db| }
      with_ins_app(first) do |app|
        app.identity_passphrase_held?.should be_false
        app.ins_act("identity-set-up")
        app.identity_options[0].kind.should eq(:make)
        ins_to_new_key!(app)
        "s3cret words".each_char { |ch| app.identity_type_char(ch) }
        app.identity_passphrase_held?.should be_true
        ins_open!(app, second)
        app.ins_mode.tree?.should be_true
        app.identity_passphrase_held?.should be_false

        # The key is made, and its passphrase waits for the agent step.
        app.ins_act("identity-set-up")
        ins_to_new_key!(app)
        "s3cret words".each_char { |ch| app.identity_type_char(ch) }
        app.ins_act("identity-next")
        File.exists?(File.join(home.dir, ".ssh", Burl::Identity::BURL_KEY)).should be_true
        app.identity_passphrase_held?.should be_true
        ins_open!(app, third)
        app.ins_mode.tree?.should be_true
        app.identity_passphrase_held?.should be_false
      end
    end
  end

  it "holds no passphrase once the dialog is left with Escape" do
    with_ins_home do |home|
      first = ins_notebook(home, "first") { |_db| }
      with_ins_app(first) do |app|
        app.ins_act("identity-set-up")
        ins_to_new_key!(app)
        "s3cret words".each_char { |ch| app.identity_type_char(ch) }
        app.identity_passphrase_held?.should be_true
        app.ins_act("escape")
        app.ins_mode.identity?.should be_false
        app.identity_passphrase_held?.should be_false
      end
    end
  end

  it "writes no pin for the notebook opened while the name step stood on this file only" do
    with_ins_home do |home|
      first = ins_notebook(home, "first") { |_db| }
      second = ins_notebook(home, "second") { |_db| }
      with_ins_app(first) do |app|
        app.identity_take_key_file!(home.root.key_path).should be_nil
        app.ins_act("identity-scope")
        ins_open!(app, second)
        app.ins_act("identity-next")
        home.store.config.pins.should be_empty
        app.ins_mode.tree?.should be_true
      end
    end
  end
end
