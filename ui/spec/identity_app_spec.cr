require "./spec_helper"
require "../src/burl_ui/*"
require "./support/write_causes"

# Plan 411 ID1-ROOT: the identity walkthrough and the save it refuses,
# driven through the same verbs the render scenarios use, against a real
# OpenSSH ssh-agent and real ssh-keygen in a throwaway HOME. HOME, the
# config directory and the agent are all this spec's own, so nothing
# reaches the ~/.ssh, the agent or the identity.json of whoever runs it.

class Burl::UI::App
  def idapp_step(step : String) : Nil
    run_script(step)
  end

  def idapp_type(text : String) : Nil
    text.each_char { |ch| identity_type_char(ch) }
  end

  def idapp_state : {String, String}
    {@identity_step, identity_options[@identity_choice]?.try(&.label) || ""}
  end
end

class IdentityAppSpecAgent
  getter dir : String
  getter socket : String

  def self.tool(name : String) : String
    Process.find_executable(name) || raise "#{name} is not on PATH; the identity app specs need OpenSSH's tools"
  end

  def initialize
    @dir = File.tempname("burl-idapp")
    Dir.mkdir(@dir, 0o700)
    Dir.mkdir(File.join(@dir, ".ssh"), 0o700)
    @socket = File.join(@dir, "agent.sock")
    env = {"DISPLAY" => nil, "SSH_ASKPASS" => nil, "SSH_ASKPASS_REQUIRE" => nil} of String => String?
    @process = Process.new(self.class.tool("ssh-agent"), ["-D", "-a", @socket], env: env,
      output: Process::Redirect::Close, error: Process::Redirect::Close)
    deadline = Time.instant + 5.seconds
    until File.exists?(@socket)
      raise "ssh-agent made no socket in 5 s" if Time.instant > deadline
      sleep 10.milliseconds
    end
  end

  def ssh(name : String, args : Array(String)) : String
    buf = IO::Memory.new
    status = Process.run(self.class.tool(name), args, output: buf, error: buf,
      env: {"HOME" => @dir, "SSH_AUTH_SOCK" => @socket, "DISPLAY" => nil} of String => String?)
    raise "#{name} #{args.join(' ')}: #{buf}" unless status.success?
    buf.to_s
  end

  def held : Array(Bytes)
    Burl::Identity.held_keys(@socket)
  end

  def close : Nil
    @process.terminate rescue nil
    @process.wait rescue nil
    FileUtils.rm_rf(@dir)
  end
end

private def with_idapp(&)
  agent = IdentityAppSpecAgent.new
  saved = {"HOME" => ENV["HOME"]?, "BURL_UI_SETTINGS" => ENV["BURL_UI_SETTINGS"]?,
           "BURL_HOSTNAME" => ENV["BURL_HOSTNAME"]?}
  saved_identity = Burl::Attribution.identity
  saved_process = Burl::Attribution.process
  ENV["HOME"] = agent.dir
  ENV["BURL_UI_SETTINGS"] = File.join(agent.dir, "settings.json")
  ENV["BURL_HOSTNAME"] = "lenovo"
  store = Burl::Identity::Store.new(File.join(agent.dir, "config"), agent.socket)
  Burl::Attribution.identity = store
  Burl::Attribution.process = Burl::Attribution.person("ui")
  begin
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Welcome", body: "Start here.")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.idapp_select!(note.id)
      yield app, agent, store, db
    end
  ensure
    Burl::Attribution.identity = saved_identity
    Burl::Attribution.process = saved_process
    saved.each { |k, v| v ? (ENV[k] = v) : ENV.delete(k) }
    agent.close
  end
end

describe "the identity walkthrough" do
  it "makes a burl key with a passphrase, adds it to the agent, and turns identity on for every file" do
    with_idapp do |app, agent, store, _|
      app.idapp_step("settings")
      app.idapp_step("identity-set-up")
      app.idapp_state.should eq({"key", "Make a new key for burl"})
      app.idapp_type("pw-spec")
      app.idapp_step("identity-next")
      key = File.join(agent.dir, ".ssh", Burl::Identity::BURL_KEY)
      File.exists?(key).should be_true
      # A plain agent does not read ~/.ssh, so the key is not in it yet.
      app.idapp_state[0].should eq("agent")
      agent.held.should be_empty
      app.idapp_step("identity-next")
      app.idapp_state[0].should eq("name")
      agent.held.size.should eq(1)
      app.idapp_step("identity-next")
      app.mode.should eq(Burl::UI::App::Mode::Settings)
      root = store.config.global.not_nil!
      root.name.should eq("lenovo")
      root.key_path.should eq(key)
      agent.held.should eq([root.public_key])
    end
  end

  it "pins this file from pin..., and leaves the global choice off" do
    with_idapp do |app, agent, store, db|
      agent.ssh("ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-C", "spec", "-f", File.join(agent.dir, ".ssh", "a_ed25519")])
      app.idapp_step("settings")
      app.idapp_step("identity-pin")
      app.idapp_step("identity-choose-next")
      app.idapp_state[1].should start_with("~/.ssh/a_ed25519")
      app.idapp_step("identity-next")
      app.idapp_step("identity-next")
      store.config.global.should be_nil
      store.config.pinned?(db.path).should be_true
      app.identity_pinned?.should be_true
    end
  end

  it "turns identity off from change..., the last option of step 1" do
    with_idapp do |app, agent, store, _|
      path = File.join(agent.dir, ".ssh", "a_ed25519")
      agent.ssh("ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-C", "spec", "-f", path])
      store.update! { |c| c.global = Burl::Identity::Root.from_pub("#{path}.pub", "lenovo").not_nil! }
      app.idapp_step("settings")
      app.idapp_step("identity-set-up")
      # It opens on the key in use, then the import, then the way out.
      app.idapp_state[1].should start_with("~/.ssh/a_ed25519")
      app.idapp_step("identity-choose-next")
      app.idapp_step("identity-choose-next")
      app.idapp_state.should eq({"key", "Turn identity off"})
      app.identity_go_label.should eq("Turn off")
      app.idapp_step("identity-next")
      store.config.global.should be_nil
    end
  end
end

describe "a save identity cannot sign" do
  it "keeps the text, says to run ssh-add in the footer, and goes through once the key is added" do
    with_idapp do |app, agent, store, db|
      path = File.join(agent.dir, ".ssh", Burl::Identity::BURL_KEY)
      agent.ssh("ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-C", "spec", "-f", path])
      store.update! { |c| c.global = Burl::Identity::Root.from_pub("#{path}.pub", "lenovo").not_nil! }
      signed = -> { db.db.scalar("SELECT count(*) FROM attribution_writes WHERE signature IS NOT NULL").as(Int64) }
      # Out of reach, so the key-file fallback (REVIEW 1686 Q5) cannot cover for the agent.
      File.rename(path, "#{path}.away")
      app.idapp_step("edit-body")
      app.idapp_type_body("x")
      app.idapp_step("save")
      app.footer_file_details.should eq(
        "not saved: your key is not in ssh-agent - run ssh-add ~/.ssh/burl_ed25519 - your text is kept")
      app.sign_refused?.should be_true
      signed.call.should eq(0)
      File.rename("#{path}.away", path)
      agent.ssh("ssh-add", [path])
      app.idapp_step("save")
      app.sign_refused?.should be_false
      signed.call.should eq(1)
    end
  end
end

class Burl::UI::App
  def idapp_select!(id : Int64) : Nil
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def idapp_type_body(text : String) : Nil
    run_script("type:#{text}")
  end
end

class Burl::UI::App
  # One autosave frame, past the refusal backoff (keep_edits_spec's way).
  def idapp_body : String
    body_text
  end

  def idapp_autosave! : Nil
    @write_retry_frame = @frame
    write_to_database!(10.0)
  end
end

# A fake agent that fails (burl-support's F1 and F2): `:dies` reads a
# request and hangs up, `:silent` reads it and never answers. `requests`
# counts what reached it, so a spec can say no sign was asked for.
class IdAppFakeAgent
  getter requests = 0

  def initialize(path : String, mode : Symbol)
    @server = UNIXServer.new(path)
    spawn do
      while client = @server.accept?
        spawn serve(client, mode)
      end
    end
  end

  private def serve(client : UNIXSocket, mode : Symbol) : Nil
    header = Bytes.new(4)
    while client.read_fully?(header)
      client.read_fully(Bytes.new(IO::ByteFormat::BigEndian.decode(UInt32, header)))
      @requests += 1
      break if mode == :dies
      sleep 5.seconds
    end
  ensure
    client.close rescue nil
  end

  def close : Nil
    @server.close rescue nil
  end
end

private def idapp_turn_on_with(agent : IdentityAppSpecAgent, socket : String, timeout = Burl::Identity::UI_SIGN_TIMEOUT) : Burl::Identity::Store
  path = File.join(agent.dir, ".ssh", Burl::Identity::BURL_KEY)
  agent.ssh("ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-C", "spec", "-f", path])
  store = Burl::Identity::Store.new(File.join(agent.dir, "config"), socket, timeout)
  store.update! { |c| c.global = Burl::Identity::Root.from_pub("#{path}.pub", "lenovo").not_nil! }
  Burl::Attribution.identity = store
end

describe "a save the agent fails" do
  it "keeps burl-ui up and the text kept when the agent dies mid-sign (F1)" do
    with_idapp do |app, agent, _, db|
      fake = IdAppFakeAgent.new(File.join(agent.dir, "dies.sock"), :dies)
      idapp_turn_on_with(agent, File.join(agent.dir, "dies.sock"))
      app.idapp_step("edit-body")
      app.idapp_type_body("kept-f1")
      app.idapp_step("save")
      fake.requests.should be > 0
      app.sign_refused?.should be_true
      app.footer_save_state.should eq("not saved")
      app.idapp_body.should contain("kept-f1")
      db.db.scalar("SELECT count(*) FROM attribution_writes WHERE signature IS NOT NULL").as(Int64).should eq(0)
      fake.close
    end
  end

  it "says the agent did not answer, and the autosave asks it no more until Ctrl+S (F2)" do
    with_idapp do |app, agent, _, _|
      sock = File.join(agent.dir, "silent.sock")
      fake = IdAppFakeAgent.new(sock, :silent)
      idapp_turn_on_with(agent, sock, 0.3.seconds)
      app.idapp_step("edit-body")
      app.idapp_type_body("kept-f2")
      app.idapp_step("save")
      app.footer_file_details.should eq(
        "not saved: ssh-agent did not answer - is a passphrase prompt waiting? - your text is kept")
      app.sign_paused?.should be_true
      asked = fake.requests
      asked.should be > 0
      3.times { app.idapp_autosave! }
      fake.requests.should eq(asked)
      app.idapp_body.should contain("kept-f2")
      # The positive control: Ctrl+S asks again.
      app.idapp_step("save")
      fake.requests.should be > asked
      fake.close
    end
  end
end

describe "an identity.json this build cannot read (F3)" do
  it "reads as unreadable in Settings, and turning identity on keeps the file aside" do
    with_idapp do |app, agent, store, _|
      Dir.mkdir_p(store.dir)
      file = File.join(store.dir, Burl::Identity::FILE)
      newer = %({"version": 2, "global": [{"roots": []}]}\n)
      File.write(file, newer)
      app.identity_unreadable.should eq(file)
      app.idapp_step("settings")
      app.idapp_step("identity-set-up")
      app.idapp_step("identity-next")
      app.idapp_step("identity-next")
      app.idapp_step("identity-next")
      app.mode.should eq(Burl::UI::App::Mode::Settings)
      moved = Dir.children(store.dir).find(&.starts_with?("#{Burl::Identity::FILE}.unreadable-")).not_nil!
      File.read(File.join(store.dir, moved)).should eq(newer)
      store.config.global.not_nil!.name.should eq("lenovo")
      app.identity_unreadable.should be_nil
    end
  end
end

class Burl::UI::App
  @idapp_pressed = false

  # A press outside the body while editing, through the same
  # `#leave_body_editor_then` a real one takes (`#update_edit_body`);
  # true when the press went through, which a held leave refuses.
  def idapp_press_away! : Bool
    @idapp_pressed = false
    leave_body_editor_then { @idapp_pressed = true }
    @idapp_pressed
  end

  # A gesture's flush (a task ticked, a cell committed): false when refused.
  def idapp_gesture_flush! : Bool
    flush_body_or_defer!
  end
end

# burl-support's re-run on 4cb7344a, ruled by burl-coordinator: after a
# sign the agent never answered, no flush asks it again until Ctrl+S;
# each one is refused before the agent is asked, and the text stays in
# the editor (the held body), as a refused flush under a held lock keeps it.
describe "flushes after an agent that did not answer (F2 residual)" do
  it "asks nothing on Escape, a press away or a gesture flush, keeps the text, and Ctrl+S asks again" do
    with_idapp do |app, agent, _, _|
      sock = File.join(agent.dir, "silent.sock")
      fake = IdAppFakeAgent.new(sock, :silent)
      idapp_turn_on_with(agent, sock, 0.3.seconds)
      app.idapp_step("edit-body")
      app.idapp_type_body("kept-residual")
      app.idapp_step("save")
      app.sign_paused?.should be_true
      asked = fake.requests
      app.idapp_step("escape")
      app.mode.should eq(Burl::UI::App::Mode::EditBody)
      app.idapp_press_away!.should be_false
      app.idapp_gesture_flush!.should be_false
      fake.requests.should eq(asked)
      app.idapp_body.should contain("kept-residual")
      app.footer_file_details.should eq(Burl::UI::Footer::AGENT_SILENT)
      app.idapp_step("save")
      fake.requests.should be > asked
      fake.close
    end
  end

  it "keeps the text in the recovered folder at quit, without asking the agent" do
    with_idapp do |app, agent, _, _|
      recovered = File.join(agent.dir, "recovered")
      saved = ENV[Burl::UI::Recovered::DIR_ENV]?
      ENV[Burl::UI::Recovered::DIR_ENV] = recovered
      begin
        sock = File.join(agent.dir, "silent.sock")
        fake = IdAppFakeAgent.new(sock, :silent)
        idapp_turn_on_with(agent, sock, 0.3.seconds)
        app.idapp_step("edit-body")
        app.idapp_type_body("kept-at-quit")
        app.idapp_step("save")
        asked = fake.requests
        app.ready_to_quit?.should be_true
        fake.requests.should eq(asked)
        kept = Dir.children(recovered).map { |f| File.read(File.join(recovered, f)) }.join
        kept.should contain("kept-at-quit")
        fake.close
      ensure
        saved ? (ENV[Burl::UI::Recovered::DIR_ENV] = saved) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
      end
    end
  end

  # plan 285, NEWERQUITLOSS-R2, unsigned arm: the keep's write fails (a
  # recovered folder that cannot be made), so the quit is refused once.
  it "refuses a quit once when the unsigned text could not be kept, and lets the second go through" do
    with_idapp do |app, agent, _, _|
      blocker = File.join(agent.dir, "a-file")
      File.write(blocker, "not a folder")
      saved = ENV[Burl::UI::Recovered::DIR_ENV]?
      ENV[Burl::UI::Recovered::DIR_ENV] = File.join(blocker, "recovered")
      begin
        sock = File.join(agent.dir, "silent.sock")
        fake = IdAppFakeAgent.new(sock, :silent)
        idapp_turn_on_with(agent, sock, 0.3.seconds)
        app.idapp_step("edit-body")
        app.idapp_type_body("lost-at-quit")
        app.idapp_step("save")
        app.ready_to_quit?.should be_false
        File.exists?(File.join(blocker, "recovered")).should be_false # the fixture fired: the write failed
        app.link_status_refusal.should eq(Burl::UI::Footer::QUIT_NOT_KEPT)
        app.idapp_body.should contain("lost-at-quit")
        app.ready_to_quit?.should be_true
        fake.close
      ensure
        saved ? (ENV[Burl::UI::Recovered::DIR_ENV] = saved) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
      end
    end
  end
end

describe "an identity.json that is a directory (F3 residual A)" do
  it "reads as unreadable, and a save goes through unsigned with burl-ui still up" do
    with_idapp do |app, _, store, db|
      Dir.mkdir_p(File.join(store.dir, Burl::Identity::FILE))
      app.identity_unreadable.should eq(File.join(store.dir, Burl::Identity::FILE))
      app.idapp_step("edit-body")
      app.idapp_type_body("kept-dir")
      app.idapp_step("save")
      app.sign_refused?.should be_false
      db.db.scalar("SELECT count(*) FROM blocks WHERE text LIKE '%kept-dir%'").as(Int64).should eq(1)
    end
  end
end

class Burl::UI::App
  # One script step as the frame loop runs it: a refused write leaves the
  # action as a loop refusal (`#loop_refusal?`), and ui.cr's backstop
  # answers it with `#note_refused_write!`, as here.
  def idapp_frame_step(step : String) : Nil
    run_script(step)
  rescue ex : Burl::WriteRefused | Burl::PathEmptyRefused | Burl::Database::CheckpointBusy
    note_refused_write!(ex)
  end

  def idapp_detect_external! : Nil
    detect_external_change!
  end

  def idapp_torn? : Bool
    !@torn_read_since.nil?
  end

  # A write from another program: its own connection, as burl-mcp's, so
  # `PRAGMA data_version` moves for this one.
  def self.idapp_outside(path : String, &) : Nil
    other = Burl::Database.open(path)
    begin
      yield Burl::Notes.new(other.db, writer: nil)
    ensure
      other.close
    end
  end

  def idapp_tree_titles : Array(String)
    @notes.all.map(&.title) & @tree.items.map(&.title)
  end
end

private def idapp_paused(app, agent, sock : String, text : String) : IdAppFakeAgent
  fake = IdAppFakeAgent.new(sock, :silent)
  idapp_turn_on_with(agent, sock, 0.3.seconds)
  app.idapp_step("edit-body")
  app.idapp_type_body(text)
  app.idapp_frame_step("save")
  app.sign_paused?.should be_true
  fake
end

# burl-fable's pass on 4b4e4a8f, ruled by burl-coordinator.
describe "the pause after an agent that did not answer (burl-fable)" do
  it "holds through the frame loop's backstop: resolve-conflicts and an open ask nothing (item 1)" do
    with_idapp do |app, agent, _, db|
      fake = idapp_paused(app, agent, File.join(agent.dir, "s.sock"), "kept-1")
      asked = fake.requests
      2.times { app.idapp_frame_step("resolve-conflicts") }
      app.sign_paused?.should be_true
      other = File.join(agent.dir, "other.burl")
      Burl::Database.create(other).close
      begin
        app.open_database!(other)
      rescue ex : Burl::WriteRefused
        app.note_refused_write!(ex)
      end
      app.sign_paused?.should be_true
      fake.requests.should eq(asked)
      app.idapp_body.should contain("kept-1")
      fake.close
    end
  end

  it "pauses when an outside write's adoption is what the agent did not answer (item 1)" do
    with_idapp do |app, agent, _, db|
      fake = IdAppFakeAgent.new(File.join(agent.dir, "s.sock"), :silent)
      idapp_turn_on_with(agent, File.join(agent.dir, "s.sock"), 0.3.seconds)
      app.idapp_step("edit-body")
      app.idapp_type_body("kept-adopt")
      Burl::UI::App.idapp_outside(db.path) { |notes| notes.create(nil, "From burl-mcp") }
      app.idapp_detect_external!
      app.sign_paused?.should be_true
      app.idapp_torn?.should be_false
      fake.close
    end
  end

  it "adopts an outside rename while paused, and keeps the typed text (item 4)" do
    with_idapp do |app, agent, _, db|
      fake = idapp_paused(app, agent, File.join(agent.dir, "s.sock"), "kept-4")
      asked = fake.requests
      id = 0_i64
      Burl::UI::App.idapp_outside(db.path) { |notes| id = notes.create(nil, "Before").id }
      app.idapp_detect_external!
      Burl::UI::App.idapp_outside(db.path) { |notes| notes.rename(id, "Renamed by burl-mcp") }
      app.idapp_detect_external!
      app.idapp_tree_titles.should contain("Renamed by burl-mcp")
      app.idapp_body.should contain("kept-4")
      app.mode.should eq(Burl::UI::App::Mode::EditBody)
      fake.requests.should eq(asked)
      fake.close
    end
  end

  it "ends when identity is turned off, and the autosave writes the text unsigned (item 3)" do
    with_idapp do |app, agent, store, db|
      recovered = File.join(agent.dir, "recovered")
      saved = ENV[Burl::UI::Recovered::DIR_ENV]?
      ENV[Burl::UI::Recovered::DIR_ENV] = recovered
      begin
        fake = idapp_paused(app, agent, File.join(agent.dir, "s.sock"), "kept-3")
        app.idapp_step("settings")
        app.idapp_step("identity-set-up")
        until app.idapp_state[1] == "Turn identity off"
          app.idapp_step("identity-choose-next")
        end
        app.idapp_step("identity-next")
        store.config.global.should be_nil
        app.sign_paused?.should be_false
        app.idapp_autosave!
        db.db.scalar("SELECT count(*) FROM blocks WHERE text LIKE '%kept-3%'").as(Int64).should eq(1)
        app.ready_to_quit?.should be_true
        Dir.exists?(recovered).should be_false
        fake.close
      ensure
        saved ? (ENV[Burl::UI::Recovered::DIR_ENV] = saved) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
      end
    end
  end

  it "opens the walkthrough within 3 s when the agent does not answer a list, and says so (item 2)" do
    with_idapp do |app, agent, store, _|
      sock = File.join(agent.dir, "s.sock")
      fake = IdAppFakeAgent.new(sock, :silent)
      Burl::Attribution.identity = Burl::Identity::Store.new(store.dir, sock, Burl::Identity::UI_SIGN_TIMEOUT)
      app.idapp_step("settings")
      Burl::Identity.forget_last_held_keys_timeout!
      app.idapp_step("identity-set-up")
      # The 3 s is held by the list deadline, a constant. That the list
      # deadline governed, not the sign's 10 s, is read off the list that
      # timed out, not timed (plan 281 LOADBOUNDS-3; LOADBOUNDS-2 had it
      # landing below the midpoint of the two, 6 s).
      Burl::Identity::UI_LIST_TIMEOUT.should be < 3.seconds
      Burl::Identity.last_held_keys_timeout.should eq(Burl::Identity::UI_LIST_TIMEOUT)
      app.mode.should eq(Burl::UI::App::Mode::Identity)
      app.identity_agent_silent?.should be_true
      fake.close
    end
  end
end

# Plan 411 ID1-LINK (REVIEW 1555): the machines row, the Identity dialog
# and the picker, driven by the verbs the link-* scenarios use, with a real
# agent signing this machine's half.
class Burl::UI::App
  def idapp_error : String?
    @identity_error
  end

  def idapp_choice : Int32
    @identity_choice
  end

  # What the picker drew on the last frame, as `draw_link_pick_step` leaves it.
  def idlink_seen=(fingerprints : Array(String)) : Nil
    @link_seen = fingerprints.each_with_index.to_h { |fp, i| {i, fp} }
  end

  # The machine under the pointer when the button went down (M1).
  def idlink_pressed=(fingerprint : String?) : Nil
    @link_pressed = fingerprint
  end

  # How many picker rows the last frame fitted (L4).
  def idlink_fit=(rows : Int32) : Nil
    @link_fit = rows
  end

  def idlink_seen_from(first : Int32, fingerprints : Array(String)) : Nil
    @link_seen = fingerprints.each_with_index.to_h { |fp, i| {first + i, fp} }
  end

  # The next frame: `machines_row_shown?` is decided once a frame.
  def idlink_tick : Nil
    @frame += 1
  end
end

private def idlink_key(agent : IdentityAppSpecAgent, name : String, add : Bool, pass : String = "") : Burl::Identity::Root
  path = File.join(agent.dir, ".ssh", "#{name}_ed25519")
  agent.ssh("ssh-keygen", ["-q", "-t", "ed25519", "-N", pass, "-C", name, "-f", path])
  agent.ssh("ssh-add", [path]) if add
  Burl::Identity::Root.from_pub("#{path}.pub", name).not_nil!
end

private def idlink_halves(db) : Int64
  db.db.scalar("SELECT count(*) FROM cross_signatures").as(Int64)
end

describe "linking a machine (ID1-LINK)" do
  it "signs this machine's half from the picker, lists the machine as pending, and as linked once its half arrives" do
    with_idapp do |app, agent, store, db|
      home = idlink_key(agent, "lenovo", add: true)
      mac = idlink_key(agent, "mac", add: true)
      store.update! { |c| c.global = home }
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, mac) }
      app.idapp_step("settings")
      app.machines_row_label.should eq("Machines: none linked")
      app.idapp_step("identity-machines")
      app.idapp_state[0].should eq("machines")
      app.link_listed.should be_empty
      app.idapp_step("identity-link-open")
      app.idapp_state[0].should eq("link")
      app.link_candidates.map(&.name).should eq(["mac"])
      app.idapp_step("link-machine:0")
      app.idapp_error.should be_nil
      app.idapp_state[0].should eq("machines")
      idlink_halves(db).should eq(1)
      app.link_listed.map { |m| {m.name, m.state} }.should eq([{"mac", Burl::Identity::Link::State::Pending}])
      app.link_candidates.should be_empty
      app.linked_count.should eq(0)
      # The Mac's half arrives (as with its copy): the link completes by itself.
      signature = store.signer(mac).sign(Burl::Identity::Link.statement(Burl::Identity::Link.notebook_of(db.db).not_nil!, mac.fingerprint, home.fingerprint))
      Burl::WriteTransaction.open(db.db) do |conn|
        conn.exec("INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES (?, ?, ?)",
          mac.fingerprint, home.fingerprint, signature)
      end
      app.link_listed.map { |m| {m.name, m.state} }.should eq([{"mac", Burl::Identity::Link::State::Linked}])
      app.machines_row_label.should eq("Machines: 1 linked")
    end
  end

  it "refuses with the ssh-add line when the agent does not hold this machine's key, and writes nothing" do
    with_idapp do |app, agent, store, db|
      home = idlink_key(agent, "lenovo", add: false)
      mac = idlink_key(agent, "mac", add: false)
      store.update! { |c| c.global = home }
      File.delete(File.join(agent.dir, ".ssh", "lenovo_ed25519")) # no key-file fallback (REVIEW 1686 Q5)
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, mac) }
      app.idapp_step("settings")
      app.idapp_step("identity-machines")
      app.idapp_step("identity-link-open")
      app.idapp_step("link-machine:0")
      app.idapp_state[0].should eq("link")
      app.idapp_error.not_nil!.should contain("run ssh-add #{File.join(agent.dir, ".ssh", "lenovo_ed25519").sub(agent.dir, "~")}")
      idlink_halves(db).should eq(0)
      app.link_candidates.map(&.name).should eq(["mac"])
    end
  end

  it "goes back from the picker to the dialog, opens it with Enter, and moves no unseen choice" do
    with_idapp do |app, agent, store, _|
      store.update! { |c| c.global = idlink_key(agent, "lenovo", add: false) }
      app.idapp_step("settings")
      app.idapp_step("identity-machines")
      app.idapp_step("identity-next")
      app.idapp_state[0].should eq("link")
      before = app.idapp_choice
      app.idapp_step("identity-choose-next")
      app.idapp_step("identity-choose-prev")
      app.idapp_step("identity-choose-next")
      app.idapp_choice.should eq(before)
      app.idapp_step("identity-back")
      app.idapp_state[0].should eq("machines")
      app.idapp_step("escape")
      app.mode.should_not eq(Burl::UI::App::Mode::Identity)
    end
  end

  it "draws no machines row with identity off, and the rows below close up into its place" do
    # REVIEW 1686: measured from the section's last always-present row, the
    # default's line, since the row under the old identity row is no longer
    # the machines row.
    with_idapp do |app, agent, store, _|
      app.idapp_step("settings")
      off_rows = app.settings_form_rows
      app.settings_row_present?(Burl::UI::App::SETTINGS_ROW_MACHINES).should be_false
      gap_off = app.settings_control_bounds(Burl::UI::App::SETTINGS_ROW_THIS_FILE).y -
                app.settings_control_bounds(Burl::UI::App::SETTINGS_ROW_ID_OTHERS_LINE).y
      gap_off.should eq(Burl::UI::App::SETTINGS_ROW_H)
      store.update! { |c| c.global = idlink_key(agent, "lenovo", add: false) }
      app.idlink_tick
      app.settings_row_present?(Burl::UI::App::SETTINGS_ROW_MACHINES).should be_true
      app.settings_form_rows.should eq(off_rows + 1)
      gap_on = app.settings_control_bounds(Burl::UI::App::SETTINGS_ROW_THIS_FILE).y -
               app.settings_control_bounds(Burl::UI::App::SETTINGS_ROW_ID_OTHERS_LINE).y
      gap_on.should eq(2 * Burl::UI::App::SETTINGS_ROW_H)
    end
  end
end

private def idlink_signed_for(db, signer : String) : Array(String)
  db.db.query_all("SELECT k.name FROM cross_signatures c JOIN identity_keys k ON k.fingerprint = c.signed_fingerprint WHERE c.signer_fingerprint = ? ORDER BY k.name",
    signer, as: String)
end

describe "a Link press when the picker's list changes under it (ID1-LINK)" do
  it "signs for the machine the row showed, and signs nothing when the row now holds another" do
    with_idapp do |app, agent, store, db|
      home = idlink_key(agent, "lenovo", add: true)
      nas = idlink_key(agent, "nas", add: false)
      box = idlink_key(agent, "box", add: false)
      store.update! { |c| c.global = home }
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, nas) }
      app.idapp_step("settings")
      app.idapp_step("identity-machines")
      app.idapp_step("identity-link-open")
      # The picker drew nas, alone, at row 0.
      app.link_candidates.map(&.name).should eq(["nas"])
      app.idlink_seen = [nas.fingerprint]
      # A drain lands before the press is handled: box sorts first.
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, box) }
      app.link_candidates.map(&.name).should eq(["box", "nas"])
      app.idlink_pressed = nas.fingerprint
      app.link_press!(0)
      app.idapp_error.should eq(Burl::UI::App::LINK_LIST_CHANGED)
      idlink_signed_for(db, home.fingerprint).should be_empty
      app.idapp_state[0].should eq("link")
      # The next frame draws both; a press on nas's row signs nas, by its fingerprint.
      app.idlink_seen = [box.fingerprint, nas.fingerprint]
      app.idlink_pressed = nas.fingerprint
      app.link_press!(1)
      app.idapp_error.should be_nil
      idlink_signed_for(db, home.fingerprint).should eq(["nas"])
    end
  end

  it "signs nothing for a press on the picker's first frame, before any row was seen" do
    with_idapp do |app, agent, store, db|
      home = idlink_key(agent, "lenovo", add: true)
      nas = idlink_key(agent, "nas", add: false)
      store.update! { |c| c.global = home }
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, nas) }
      app.idapp_step("settings")
      app.idapp_step("identity-machines")
      app.idapp_step("identity-link-open")
      app.link_press!(0)
      app.idapp_error.should eq(Burl::UI::App::LINK_LIST_CHANGED)
      idlink_signed_for(db, home.fingerprint).should be_empty
    end
  end

  # burl-support2's M1: raygui fires Link on the release, wherever the
  # press began, and the list can re-sort while the button is held. Here
  # the press goes down on nas, a drain lands mid-hold, the next frame
  # draws box in row 0, and the release lands on row 0's Link. The row
  # and the last frame agree on box, and nothing was ever pressed on box.
  it "signs nothing when the list re-sorts while the button is held, though the last frame agreed" do
    with_idapp do |app, agent, store, db|
      home = idlink_key(agent, "lenovo", add: true)
      nas = idlink_key(agent, "nas", add: false)
      box = idlink_key(agent, "box", add: false)
      store.update! { |c| c.global = home }
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, nas) }
      app.idapp_step("settings")
      app.idapp_step("identity-machines")
      app.idapp_step("identity-link-open")
      app.idlink_seen = [nas.fingerprint]
      app.idlink_pressed = nas.fingerprint
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, box) }
      # The frames drawn while held: row 0 is box, and the last one says so.
      app.idlink_seen = [box.fingerprint, nas.fingerprint]
      app.link_candidates[0].name.should eq("box")
      app.link_press!(0)
      app.idapp_error.should eq(Burl::UI::App::LINK_LIST_CHANGED)
      idlink_signed_for(db, home.fingerprint).should be_empty
    end
  end

  it "signs nothing for a release on Link when the press began somewhere else" do
    with_idapp do |app, agent, store, db|
      home = idlink_key(agent, "lenovo", add: true)
      nas = idlink_key(agent, "nas", add: false)
      store.update! { |c| c.global = home }
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, nas) }
      app.idapp_step("settings")
      app.idapp_step("identity-machines")
      app.idapp_step("identity-link-open")
      app.idlink_seen = [nas.fingerprint]
      app.idlink_pressed = nil
      app.link_press!(0)
      app.idapp_error.should eq(Burl::UI::App::LINK_LIST_CHANGED)
      idlink_signed_for(db, home.fingerprint).should be_empty
      # Control: the same release, pressed on nas, signs nas.
      app.idlink_pressed = nas.fingerprint
      app.link_press!(0)
      idlink_signed_for(db, home.fingerprint).should eq(["nas"])
    end
  end

  # burl-support2's residual on M1: the list re-sorts on the very frame
  # the button goes down. The person saw nas in row 0; the press frame
  # draws box there, and so does every frame until the release. The press
  # must capture what row 0 showed before it, nas, so nothing is signed.
  it "signs nothing when the list re-sorts on the press frame itself" do
    with_idapp do |app, agent, store, db|
      home = idlink_key(agent, "lenovo", add: true)
      nas = idlink_key(agent, "nas", add: false)
      box = idlink_key(agent, "box", add: false)
      store.update! { |c| c.global = home }
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, nas) }
      app.idapp_step("settings")
      app.idapp_step("identity-machines")
      app.idapp_step("identity-link-open")
      # The frame before the press showed nas in row 0.
      app.idlink_seen = [nas.fingerprint]
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, box) }
      app.link_candidates[0].name.should eq("box")
      # The press frame: box in row 0 as the button goes down.
      app.link_press_begin!(0)
      app.idlink_seen = [box.fingerprint, nas.fingerprint]
      app.link_press!(0)
      app.idapp_error.should eq(Burl::UI::App::LINK_LIST_CHANGED)
      idlink_signed_for(db, home.fingerprint).should be_empty

      # Control: pressed and released with box shown throughout, it signs box.
      app.link_press_begin!(0)
      app.link_press!(0)
      idlink_signed_for(db, home.fingerprint).should eq(["box"])
    end
  end
end

# burl-support2's L4: a hostile copy's roots, named to sort first, must
# not push a real machine out of the picker's reach.
describe "the Link picker when more machines ask than fit (ID1-LINK)" do
  it "scrolls to a machine below the attacker's rows, says how many more there are, and links the row it showed" do
    with_idapp do |app, agent, store, db|
      home = idlink_key(agent, "lenovo", add: true)
      real = idlink_key(agent, "pauls-mbp", add: false)
      store.update! { |c| c.global = home }
      Burl::WriteTransaction.open(db.db) do |conn|
        Burl::Identity.record_root!(conn, real)
        10.times { |i| Burl::Identity.record_root!(conn, idlink_key(agent, "0000-#{i}", add: false)) }
      end
      app.idapp_step("settings")
      app.idapp_step("identity-machines")
      app.idapp_step("identity-link-open")
      app.link_candidates.size.should eq(11)
      app.link_candidates.last.name.should eq("pauls-mbp")
      app.idlink_fit = 3
      app.link_visible.map(&.name).should_not contain("pauls-mbp")
      app.link_scroll_by!(100)
      visible = app.link_visible
      visible.size.should eq(3)
      visible.last.name.should eq("pauls-mbp")
      app.link_scroll_by!(-100)
      app.link_visible.first.name.should eq("0000-0")
      app.link_scroll_by!(8)
      app.idlink_seen_from(8, app.link_visible.map(&.fingerprint))
      app.idlink_pressed = real.fingerprint
      app.link_press!(10)
      app.idapp_error.should be_nil
      idlink_signed_for(db, home.fingerprint).should eq(["pauls-mbp"])
    end
  end
end

class Burl::UI::App
  def idlink_open_dropdowns! : Nil
    @wrap_dropdown_open = true
    @theme_dropdown_open = true
    @animation_stop_dropdown_open = true
  end

  def idlink_dropdown_open? : Bool
    settings_dropdown_open?
  end
end

describe "opening the machines dialog from Settings (ID1-LINK, after RV2)" do
  # "manage..." leaves Settings for the Identity dialog, so no Settings
  # dropdown may stay open behind it: a flag left standing holds the
  # panel's wheel and click-away. RV2 added a third dropdown (Animation
  # stops); `close_settings_dropdowns!` is the one place that knows all
  # of them, and this is the case a hand-closed pair would miss.
  it "closes every Settings dropdown, Animation stops' included" do
    with_idapp do |app, agent, store, _db|
      store.update! { |c| c.global = idlink_key(agent, "lenovo", add: true) }
      app.idapp_step("settings")
      app.idlink_open_dropdowns!
      app.idlink_dropdown_open?.should be_true
      app.idapp_step("identity-machines")
      app.idapp_state[0].should eq("machines")
      app.idlink_dropdown_open?.should be_false
    end
  end
end

# REVIEW 1692: the unpin row comes and goes; what is wrong with a key is a red
# ! beside its control, only where neither the agent nor the key file can sign.
describe "the Settings identity section (REVIEW 1692)" do
  it "draws the unpin row only while a key is pinned here" do
    with_idapp do |app, agent, store, _|
      app.idapp_step("settings")
      app.settings_row_present?(Burl::UI::App::SETTINGS_ROW_ID_UNPIN).should be_false
      store.update! { |c| c.global = idlink_key(agent, "lenovo", add: false) }
      app.idapp_step("escape")
      app.idapp_step("settings")
      app.idlink_tick
      app.settings_row_present?(Burl::UI::App::SETTINGS_ROW_ID_UNPIN).should be_false
      app.identity_this_line.should eq("lenovo (key file, no passphrase) (your default)")
      app.identity_others_line.should eq("lenovo (key file, no passphrase)")
    end
  end

  it "shows no ! for a key without a passphrase that the agent lacks, and one on each control for a locked key" do
    with_idapp do |app, agent, store, _|
      app.idapp_step("settings")
      app.identity_bang(:this).should be_nil
      app.identity_bang(:others).should be_nil
      store.update! { |c| c.global = idlink_key(agent, "lenovo", add: false) }
      app.idapp_step("escape")
      app.idapp_step("settings")
      app.idlink_tick
      app.identity_bang(:this).should be_nil
      app.identity_bang(:others).should be_nil

      store.update! { |c| c.global = idlink_key(agent, "locked", add: false, pass: "secret") }
      app.idapp_step("escape")
      app.idapp_step("settings")
      app.idlink_tick
      this = app.identity_bang(:this).not_nil!
      app.identity_bang(:others).should_not be_nil
      this.state.should eq(Burl::Identity::AgentState::NotHolding)
      app.identity_bang_command(this).not_nil!.should start_with("ssh-add ")
      app.identity_bang_lines(this).first.should contain("is not allowed to save changes as locked")
      app.identity_bang_lines(this).first.should_not contain("refused")
      app.identity_this_line.should eq("locked (your default)")
    end
  end
end

# Both halves of a link between this machine and `mac`, each signed for real:
# this machine's through the picker, the Mac's as its copy would bring it.
private def idrevoke_link(app : Burl::UI::App, store : Burl::Identity::Store, db, home : Burl::Identity::Root, mac : Burl::Identity::Root) : Nil
  Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, mac) }
  app.idapp_step("settings")
  app.idapp_step("identity-machines")
  app.idapp_step("identity-link-open")
  app.idapp_step("link-machine:0")
  signature = store.signer(mac).sign(Burl::Identity::Link.statement(Burl::Identity::Link.notebook_of(db.db).not_nil!, mac.fingerprint, home.fingerprint))
  Burl::WriteTransaction.open(db.db) do |conn|
    conn.exec("INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES (?, ?, ?)",
      mac.fingerprint, home.fingerprint, signature)
  end
end

private def idrevoke_rows(db) : Int64
  db.db.scalar("SELECT count(*) FROM key_revocations").as(Int64)
end

describe "ending a machine's key from the Identity dialog (F4b)" do
  it "opens a confirmation from Revoke..., closes it on Escape without leaving the dialog, and Revoke key ends the key" do
    with_idapp do |app, agent, store, db|
      home = idlink_key(agent, "lenovo", add: true)
      mac = idlink_key(agent, "mac", add: true)
      store.update! { |c| c.global = home }
      idrevoke_link(app, store, db, home, mac)
      app.idapp_step("identity-back")
      app.link_listed.map { |m| {m.name, m.state} }.should eq([{"mac", Burl::Identity::Link::State::Linked}])
      app.revoke_open?.should be_false

      app.idapp_step("revoke-machine:0")
      app.revoke_open?.should be_true
      app.idapp_step("escape")
      app.revoke_open?.should be_false
      app.mode.should eq(Burl::UI::App::Mode::Identity)
      idrevoke_rows(db).should eq(0)

      app.idapp_step("revoke-machine:0")
      app.idapp_step("identity-revoke-confirm")
      app.idapp_error.should be_nil
      app.revoke_open?.should be_false
      idrevoke_rows(db).should eq(1)
      # The row is gone: no Ended links section, and a revoked key is never offered back.
      app.link_listed.should be_empty
      app.link_candidates.should be_empty
      app.linked_count.should eq(0)
    end
  end

  it "keeps the confirmation open with the agent's line when this machine's key is not in the agent, and writes nothing" do
    with_idapp do |app, agent, store, db|
      home = idlink_key(agent, "lenovo", add: true)
      mac = idlink_key(agent, "mac", add: true)
      store.update! { |c| c.global = home }
      idrevoke_link(app, store, db, home, mac)
      app.idapp_step("identity-back")
      # The key leaves the agent, and the key-file fallback goes with it.
      agent.ssh("ssh-add", ["-d", File.join(agent.dir, ".ssh", "lenovo_ed25519.pub")])
      File.delete(File.join(agent.dir, ".ssh", "lenovo_ed25519"))
      app.idapp_step("revoke-machine:0")
      app.idapp_step("identity-revoke-confirm")
      app.revoke_open?.should be_true
      app.idapp_error.not_nil!.should contain("ssh-add")
      idrevoke_rows(db).should eq(0)
      app.link_listed.map(&.state).should eq([Burl::Identity::Link::State::Linked])
    end
  end

  it "offers Revoke... on a linked row alone: a pending row has none, and a press there opens nothing" do
    with_idapp do |app, agent, store, db|
      home = idlink_key(agent, "lenovo", add: true)
      mac = idlink_key(agent, "mac", add: true)
      store.update! { |c| c.global = home }
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, mac) }
      app.idapp_step("settings")
      app.idapp_step("identity-machines")
      app.idapp_step("identity-link-open")
      app.idapp_step("link-machine:0")
      app.idapp_step("identity-back")
      app.link_listed.map(&.state).should eq([Burl::Identity::Link::State::Pending])
      app.idapp_step("revoke-machine:0")
      app.revoke_open?.should be_false
      app.idapp_error.should_not be_nil
    end
  end

  it "reads this machine's own key as ended by name when a linked machine ended it, and lists no machine" do
    with_idapp do |app, agent, store, db|
      home = idlink_key(agent, "lenovo", add: true)
      mac = idlink_key(agent, "mac", add: true)
      store.update! { |c| c.global = home }
      idrevoke_link(app, store, db, home, mac)
      app.link_home_ended_by.should be_nil
      Burl::Identity::Link.revoke_key!(db.db, store.signer(mac), home.fingerprint)
      app.link_home_ended_by.should eq("mac")
      app.idapp_step("identity-back")
      app.link_listed.should be_empty
    end
  end
end

# Plan 2542, ATREST L3's words: a key file others can read is not used, and
# every place that says why a key cannot sign says so in one sentence, with
# chmod as the command. Each example has its 0600 control.
class IdentityAppSpecAgent
  def idkw_stop : Nil
    @process.terminate rescue nil
    @process.wait rescue nil
  end
end

private def idkw_key(agent : IdentityAppSpecAgent, name : String, mode : Int32, pass : String = "") : Burl::Identity::Root
  path = File.join(agent.dir, ".ssh", "#{name}_ed25519")
  agent.ssh("ssh-keygen", ["-q", "-t", "ed25519", "-N", pass, "-C", name, "-f", path])
  File.chmod(path, mode)
  Burl::Identity::Root.from_pub("#{path}.pub", name).not_nil!
end

private def idkw_settings(app) : Nil
  app.idapp_step("escape")
  app.idapp_step("settings")
  app.idlink_tick
end

IDKW_SAID = "Others can read ~/.ssh/wide_ed25519, so burl is not allowed to sign with it."
IDKW_RUN  = "chmod 600 ~/.ssh/wide_ed25519"

describe "a key file others can read (plan 2542, ATREST L3)" do
  it "says so on the ! with chmod as the command, when ssh-agent does not hold the key" do
    with_idapp do |app, agent, store, _|
      root = idkw_key(agent, "wide", 0o644)
      store.update! { |c| c.global = root }
      idkw_settings(app)
      bang = app.identity_bang(:this).not_nil!
      bang.state.should eq(Burl::Identity::AgentState::NotHolding)
      app.identity_bang_lines(bang).should eq([IDKW_SAID, "Run: #{IDKW_RUN}", "Click the ! to copy the command."])
      app.identity_bang_command(bang).should eq(IDKW_RUN)

      File.chmod(root.key_path, 0o600)
      idkw_settings(app)
      app.identity_bang(:this).should be_nil
    end
  end

  it "says so on the ! with chmod as the command, when no ssh-agent is running" do
    with_idapp do |app, agent, store, _|
      root = idkw_key(agent, "wide", 0o644)
      store.update! { |c| c.global = root }
      agent.idkw_stop
      idkw_settings(app)
      bang = app.identity_bang(:others).not_nil!
      bang.state.should eq(Burl::Identity::AgentState::NoAgent)
      app.identity_bang_lines(bang).should eq([IDKW_SAID, "Run: #{IDKW_RUN}", "Click the ! to copy the command."])
      app.identity_bang_command(bang).should eq(IDKW_RUN)
    end
  end

  it "says so under the key in step 1 and in the block under the options, and copies chmod" do
    with_idapp do |app, agent, _, _|
      idkw_key(agent, "wide", 0o644)
      idkw_key(agent, "xlocked", 0o600, pass: "secret")
      app.idapp_step("settings")
      app.idapp_step("identity-set-up")
      app.idapp_step("identity-choose-next")
      app.idapp_state[1].should start_with("~/.ssh/wide_ed25519")
      wide = app.identity_options.find! { |o| o.label.starts_with?("~/.ssh/wide_ed25519") }
      wide.sub.should eq(IDKW_SAID)
      app.identity_pick_problem_text(app.identity_pick_problem.not_nil!).should eq(IDKW_SAID)
      RaylibWidgets::Clipboard.reset!
      app.idapp_step("identity-copy-key-command")
      RaylibWidgets::Clipboard.read.should eq(IDKW_RUN)

      # The control: a 0600 key with a passphrase still says it has one.
      locked = app.identity_options.find! { |o| o.label.starts_with?("~/.ssh/xlocked_ed25519") }
      locked.sub.should eq("has a passphrase: needs ssh-agent, which does not hold it")
    end
  end
end

# The sentence is drawn whole: step 1's grey line and the block under the
# options wrap a line that does not fit, and only then (plan 2542, ATREST L3).
# `measure` here is 7 pixels a character, so the widths are worked by hand.
private def idkw_measure(text : String) : Int32
  text.size * 7
end

describe "a line in step 1 that does not fit (plan 2542, ATREST L3)" do
  it "is one row when it fits, and wraps whole onto rows inside its option when it does not" do
    with_idapp do |app, _, _, _|
      fits = "signs through ssh-agent, which holds it"
      app.identity_fitted(fits, 400) { |s| idkw_measure(s) }.should eq([fits])
      app.identity_option_h(1).should eq(Burl::UI::App::IDENTITY_OPTION_H)

      rows = app.identity_fitted(IDKW_SAID, 400) { |s| idkw_measure(s) }
      rows.size.should eq(2)
      rows.join(" ").should eq(IDKW_SAID)
      rows.each { |row| idkw_measure(row).should be <= 400 }
      # The label's row and every grey row end inside the option, so the
      # option after it starts below them.
      line_h = Burl::UI::App::IDENTITY_LINE_H
      (line_h * (1 + rows.size)).should be <= app.identity_option_h(rows.size)
      app.identity_option_h(rows.size).should eq(Burl::UI::App::IDENTITY_OPTION_H + line_h)
    end
  end
end

describe "the key in use, on a line that does not fit (plan 2542, ATREST L3)" do
  it "wraps with \"- in use\" whole on one row, and every row only spaces" do
    with_idapp do |app, _, _, _|
      line = "has a passphrase: needs ssh-agent, which is not running - in use"
      rows = app.identity_fitted(line, 400) { |s| idkw_measure(s) }
      rows.should eq(["has a passphrase: needs ssh-agent, which is not running", "- in use"])
      rows.join(" ").should eq(line)
      rows.each { |row| row.each_char { |ch| (ch.ascii_control?).should be_false } }
    end
  end
end

# The footer's "not saved" when the key file is the reason (plan 2542, the
# second backlog item): it names the file and gives chmod, in the footer's
# own shape, whether or not an agent runs. A 0600 key keeps the ssh-add line.
IDKW_FOOTER = "not saved: others can read ~/.ssh/wide_ed25519 - run chmod 600 ~/.ssh/wide_ed25519 - your text is kept"

private def idkw_type_and_save(app) : Nil
  app.idapp_step("edit-body")
  app.idapp_type_body("x")
  app.idapp_step("save")
end

describe "a save refused because others can read the key file (plan 2542, ATREST L3)" do
  it "names the file and gives chmod in the footer when ssh-agent does not hold the key, and saves once it is 0600" do
    with_idapp do |app, agent, store, _|
      root = idkw_key(agent, "wide", 0o644)
      store.update! { |c| c.global = root }
      idkw_type_and_save(app)
      app.sign_refused?.should be_true
      app.footer_file_details.should eq(IDKW_FOOTER)

      File.chmod(root.key_path, 0o600)
      app.idapp_step("save")
      app.sign_refused?.should be_false
    end
  end

  it "names the file and gives chmod in the footer when no ssh-agent runs" do
    with_idapp do |app, agent, store, _|
      root = idkw_key(agent, "wide", 0o644)
      store.update! { |c| c.global = root }
      agent.idkw_stop
      idkw_type_and_save(app)
      app.sign_refused?.should be_true
      app.footer_file_details.should eq(IDKW_FOOTER)
    end
  end

  it "keeps the ssh-add line for a 0600 key with a passphrase (control)" do
    with_idapp do |app, agent, store, _|
      root = idkw_key(agent, "locked", 0o600, pass: "secret")
      store.update! { |c| c.global = root }
      idkw_type_and_save(app)
      app.footer_file_details.should eq(
        "not saved: your key is not in ssh-agent - run ssh-add ~/.ssh/locked_ed25519 - your text is kept")
    end
  end
end

# Plan 3242: what a link and a revoke say when the write is not saved.
describe "a link or a revoke that cannot be written" do
  {"a held lock", "a table from outside"}.each do |cause|
    it "Link says the file is busy, after #{cause}" do
      with_idapp do |app, agent, store, db|
        home = idlink_key(agent, "lenovo", add: true)
        mac = idlink_key(agent, "mac", add: true)
        store.update! { |c| c.global = home }
        Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, mac) }
        app.idapp_step("settings")
        app.idapp_step("identity-machines")
        app.idapp_step("identity-link-open")
        if cause == "a held lock"
          wc_holding_lock(db) { app.idapp_step("link-machine:0") }
        else
          wc_add_unknown_table(db)
          app.idapp_step("link-machine:0")
        end
        app.idapp_error.should eq("Not linked: the file is busy. Press Link again.")
        idlink_halves(db).should eq(0)
      end
    end

    it "Revoke key says the file is busy, after #{cause}" do
      with_idapp do |app, agent, store, db|
        home = idlink_key(agent, "lenovo", add: true)
        mac = idlink_key(agent, "mac", add: true)
        store.update! { |c| c.global = home }
        idrevoke_link(app, store, db, home, mac)
        app.idapp_step("identity-back")
        app.idapp_step("revoke-machine:0")
        if cause == "a held lock"
          wc_holding_lock(db) { app.idapp_step("identity-revoke-confirm") }
        else
          wc_add_unknown_table(db)
          app.idapp_step("identity-revoke-confirm")
        end
        app.idapp_error.should eq("Not revoked: the file is busy. Press Revoke key again.")
        idrevoke_rows(db).should eq(0)
      end
    end
  end
end
