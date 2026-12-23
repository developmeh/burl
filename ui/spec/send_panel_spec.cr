require "./spec_helper"
require "../src/burl_ui/*"

# The Serve panel's Send against a real host in this process (plan 412
# F3-P2, note 1321): the check, the upload on its fiber, and what the
# panel says afterwards, in the words note 1321 rules.
#
# Helpers prefixed `usp_`: every UI spec compiles into one binary.
class Burl::UI::App
  def usp_fields!(url : String, code : String) : Nil
    @mode = Mode::Serve
    @pull_url_field.set(url)
    @pull_code_field.set(code)
  end

  def usp_send_stage : String
    @send_stage
  end

  def usp_send_error : String?
    @send_error
  end

  def usp_send_note : String?
    @send_note
  end

  def usp_send_from_here : Bool
    @send_from_here
  end

  def usp_send_by_diff : Bool
    @send_by_diff
  end

  def usp_pull_stage : String
    @pull_stage
  end

  def usp_pull_fetching! : Nil
    @pull_stage = "fetching"
  end

  # Runs the upload's fiber to its end, then the frame loop's handoff.
  def usp_finish_send! : Nil
    deadline = Time.monotonic + 20.seconds
    until @send_done
      raise "the send never finished" if Time.monotonic > deadline
      sleep 5.milliseconds
    end
    send_handoff!
  end

  # Another notebook in this window, as File > Open makes it.
  def usp_open!(notes : Burl::Notes, db : Burl::Database) : Nil
    reset_to!(notes, db)
    end_notebook_swap!
  end

  def usp_retire_if_edited! : Nil
    retire_send_check_if_edited!
  end

  def usp_pull_error : String?
    @pull_error
  end

  # The Serve panel's list holds one row: `url`'s address, showing
  # `fingerprint`.
  def usp_listed!(url : String, fingerprint : String?) : Nil
    at = URI.parse(url)
    row = Burl::Discovery::Listing::Row.new("nixos", "nixos", at.host.not_nil!, at.port.not_nil!.to_u16,
      Burl::Discovery::Listing::Sources::Lan, nil, new_fingerprint: fingerprint)
    use_discovery_source!(Burl::Discovery::FakeListing.new(Burl::Discovery::Listing::Snapshot.new(
      Burl::Discovery::Listing::State::Listed, [row], taken_at: Time.utc)))
  end

  def usp_pull_check! : Nil
    pull_check!
  end

  def usp_pull_fetch! : Nil
    pull_fetch!
  end

  def usp_type_in_body!(id : Int64, text : String) : Nil
    run_script("expand-all")
    @tree.select_item(id)
    sync_body_to_selection!
    @body_note_id.should eq(id)
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end
end

private def usp_title(db : Burl::Database, title : String) : Burl::Note?
  id = db.db.query_one?("SELECT id FROM notes WHERE title = ?", title, as: Int64)
  id ? Burl::Notes.new(db.db).find(id) : nil
end

# Home serving with receiving on (or off), its config dir a scratch one so
# no pin or recent host reaches the real one.
private def usp_home(receive : Bool = true, &)
  base = File.tempname("burl-send-ui-config")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = base
  begin
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      plan = notes.create(nil, "Plan", body: "plan line")
      home.save
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: receive)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield home, host, gate, plan
      ensure
        host.close
      end
    end
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(base)
  end
end

# A fork of `plan` with one note made in it, open in an App as a person's
# second machine would hold it.
private def usp_fork_app(home : Burl::Database, plan : Burl::Note, &)
  with_test_dir do |dir|
    fork_path = File.join(dir, "fork-a-note.burl")
    Burl::Fork.write!(home, plan.id, fork_path)
    fork = Burl::Database.open(fork_path)
    begin
      forked = usp_title(fork, "Plan") || raise "the fork has no Plan"
      notes = Burl::Notes.new(fork.db)
      made = notes.create(forked.id, "Made in the fork", body: "sent home")
      fork.save
      app = Burl::UI::App.new(notes, fork)
      app.action_failure_io = IO::Memory.new
      yield app, fork, made
    ensure
      fork.close
    end
  end
end

# A plain copy of `home`, open in an App.
private def usp_copy_app(home : Burl::Database, &)
  with_test_dir do |dir|
    path = File.join(dir, "copy.burl")
    home.publish_snapshot_to(path)
    copy = Burl::Database.open(path)
    begin
      app = Burl::UI::App.new(Burl::Notes.new(copy.db), copy)
      app.action_failure_io = IO::Memory.new
      yield app, copy
    ensure
      copy.close
    end
  end
end

# Types over Plan's one line, which keeps its id.
private def usp_type_over!(db : Burl::Database, text : String) : Nil
  id = usp_title(db, "Plan").not_nil!.id
  line = db.db.query_one("SELECT stable_id FROM blocks WHERE note_id = ?", id, as: String)
  Burl::Notes.new(db.db).set_body_lines(id, [{line.as(String?), text}])
  db.save
end

# Pull's merge of the whole file, with no window.
private def usp_pull_from!(home : Burl::Database, into : Burl::Database) : Nil
  with_test_dir do |dir|
    path = File.join(dir, "pulled.burl")
    home.publish_snapshot_to(path)
    into.import_from!(path)
    into.save
  end
end

describe "the Serve panel's Send (plan 412 F3-P2)" do
  # Plan 247, Diff sync review item 7 (Paul: (a)). Predicted: a host that
  # takes a send by diff says so on /roots, and the panel sends it the
  # changes, a fraction of the file, and the note arrives; a host that
  # does not is sent the whole file, and the note arrives there too.
  it "sends by diff to a host that takes one, and the whole file to one that does not" do
    {true, false}.each do |by_diff|
      usp_home do |home, host, gate, plan|
        host.sync_enabled = by_diff
        usp_fork_app(home, plan) do |app, fork, _made|
          app.usp_fields!(host.base_url, gate.code)
          app.send_check!
          app.usp_send_error.should be_nil
          app.usp_send_by_diff.should eq(by_diff)
          app.send_now!
          app.usp_finish_send!
          app.usp_send_error.should be_nil
          usp_title(home, "Made in the fork").should_not be_nil
          sent = app.usp_send_note.not_nil!.match(/sent (\d+) bytes/).not_nil![1].to_i64
          if by_diff
            sent.should be < File.size(fork.path) // 4
          else
            sent.should be > File.size(fork.path) // 2
          end
        end
      end
    end
  end

  it "sends to an address typed without http://" do
    usp_home do |home, host, gate, plan|
      usp_fork_app(home, plan) do |app, _fork, _made|
        app.usp_fields!(host.base_url.lchop("http://"), gate.code)
        app.send_check!
        app.usp_send_error.should be_nil
        app.send_now!
        app.usp_finish_send!
        app.usp_send_error.should be_nil
        usp_title(home, "Made in the fork").should_not be_nil
      end
    end
  end

  it "checks, then sends a fork home, and says what the host did" do
    usp_home do |home, host, gate, plan|
      usp_fork_app(home, plan) do |app, _fork, _made|
        app.usp_fields!(host.base_url, gate.code)
        app.send_check!
        app.usp_send_error.should be_nil
        app.usp_send_stage.should eq("related")
        app.usp_send_from_here.should be_true
        # Nothing has moved yet: the check asks /roots only.
        usp_title(home, "Made in the fork").should be_nil

        app.send_now!
        app.usp_send_stage.should eq("sending")
        app.usp_finish_send!
        app.usp_send_stage.should eq("ask")
        app.usp_send_error.should be_nil
        app.usp_send_note.not_nil!.should contain("the host merged it (import ")
        app.usp_send_note.not_nil!.should contain("0 conflict(s) queued there for its owner")
        arrived = usp_title(home, "Made in the fork") || raise "nothing arrived at home"
        arrived.parent_id.should eq(plan.id)
      end
    end
  end

  # Plan 411: after a pull, home would merge from the tree that was
  # pulled, and this notebook's line would replace its own unasked
  # (`send_waits_spec.cr`). Pulled before the check, and after it.
  it "sends nothing while changes from that computer wait in Proposals" do
    {true, false}.each do |pulled_first|
      usp_home do |home, host, gate, plan|
        usp_copy_app(home) do |app, copy|
          usp_type_over!(home, "as home wrote it")
          usp_type_over!(copy, "as this one wrote it")
          usp_pull_from!(home, copy) if pulled_first
          app.usp_fields!(host.base_url, gate.code)
          app.send_check!
          unless pulled_first
            app.usp_send_stage.should eq("related")
            usp_pull_from!(home, copy)
            app.send_now!
          end
          copy.pending_conflicts.size.should eq(1)
          app.usp_send_stage.should eq("ask")
          app.usp_send_error.should eq("1 change from that computer waits for you in Proposals. " \
                                       "Answer it, then send again. Nothing was sent.")
          Burl::Notes.new(home.db).find(plan.id).not_nil!.body.should eq("as home wrote it")
        end
      end
    end
  end

  # The snapshot reads committed content, so the panel saves the body
  # editor's unsaved typing first. Without that, the words typed last
  # before pressing Send now would stay behind.
  it "sends typing the autosaver has not written yet" do
    usp_home do |home, host, gate, plan|
      usp_fork_app(home, plan) do |app, _fork, made|
        app.usp_type_in_body!(made.id, "typed just now ")
        app.usp_fields!(host.base_url, gate.code)
        app.send_check!
        app.send_now!
        app.usp_finish_send!
        app.usp_send_error.should be_nil
        arrived = usp_title(home, "Made in the fork") || raise "nothing arrived at home"
        arrived.body.should contain("typed just now")
      end
    end
  end

  it "reads Pull's lines, not the fork line, for a related notebook that is not this host's fork" do
    usp_home do |home, host, gate, _plan|
      with_test_dir do |dir|
        copy_path = File.join(dir, "copy.burl")
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          app = Burl::UI::App.new(Burl::Notes.new(copy.db), copy)
          app.usp_fields!(host.base_url, gate.code)
          app.send_check!
          app.usp_send_error.should be_nil
          app.usp_send_stage.should eq("related")
          app.usp_send_from_here.should be_false
        ensure
          copy.close
        end
      end
    end
  end

  it "refuses a host that shares no history at the check, before anything is sent" do
    usp_home do |home, host, gate, _plan|
      with_test_db do |stranger|
        notes = Burl::Notes.new(stranger.db)
        notes.create(nil, "Elsewhere", body: "x")
        stranger.save
        root_before = home.merkle.root_hash
        app = Burl::UI::App.new(notes, stranger)
        app.usp_fields!(host.base_url, gate.code)
        app.send_check!
        app.usp_send_stage.should eq("ask")
        error = app.usp_send_error.not_nil!
        error.should start_with("no shared root")
        error.should end_with("Nothing was sent")
        home.merkle.root_hash.should eq(root_before)
      end
    end
  end

  it "says the host refused it, that nothing was sent, and what to do, when receiving is off" do
    usp_home(receive: false) do |home, host, gate, plan|
      usp_fork_app(home, plan) do |app, _fork, _made|
        app.usp_fields!(host.base_url, gate.code)
        app.send_check!
        app.usp_send_stage.should eq("related")
        app.send_now!
        app.usp_finish_send!
        where = host.base_url.lchop("http://")
        app.usp_send_error.should eq(
          "Send rejected by #{where}: receiving is disabled on this host. Nothing was sent. " \
          "On that machine, stop Serve, tick \"Let other devices send changes back\", " \
          "and start it again.")
        app.usp_send_stage.should eq("ask")
        usp_title(home, "Made in the fork").should be_nil
      end
    end
  end

  it "says nothing answered, and names the file route, when nothing serves at the address" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Here", body: "x")
      db.save
      server = TCPServer.new("127.0.0.1", 0)
      port = server.local_address.port
      server.close
      app = Burl::UI::App.new(notes, db)
      app.usp_fields!("http://127.0.0.1:#{port}", "123456")
      app.send_check!
      app.usp_send_stage.should eq("ask")
      app.usp_send_error.should eq(Burl::Serve::Client.unreachable_sentence("http://127.0.0.1:#{port}", db.path))
      app.usp_send_error.not_nil!.should contain("To bring #{File.basename(db.path)} there")
    end
  end

  # A check answers for the notebook it was made in. Without this, opening
  # another notebook kept "Send now" live, and it uploaded a notebook the
  # host was never asked about (burl-support's F1 on b096f41e).
  it "retires a check made in another notebook, and sends nothing" do
    usp_home do |home, host, gate, plan|
      usp_fork_app(home, plan) do |app, _fork, _made|
        app.usp_fields!(host.base_url, gate.code)
        app.send_check!
        app.usp_send_stage.should eq("related")
        with_test_db do |other|
          other_notes = Burl::Notes.new(other.db)
          other_notes.create(nil, "Never asked about", body: "x")
          other.save
          imports_before = home.db.scalar("SELECT count(*) FROM imports").as(Int64)
          app.usp_open!(other_notes, other)
          app.send_now!
          app.usp_send_stage.should eq("ask")
          home.db.scalar("SELECT count(*) FROM imports").as(Int64).should eq(imports_before)
          usp_title(home, "Never asked about").should be_nil
        end
      end
    end
  end

  # The control: the same fields, the same notebook, and the check stands.
  it "keeps a check while the notebook and the fields are the ones asked about" do
    usp_home do |home, host, gate, plan|
      usp_fork_app(home, plan) do |app, _fork, _made|
        app.usp_fields!(host.base_url, gate.code)
        app.send_check!
        app.usp_retire_if_edited!
        app.usp_send_stage.should eq("related")
      end
    end
  end

  it "retires Pull's check made in another notebook, and fetches nothing" do
    usp_home do |home, host, gate, plan|
      usp_fork_app(home, plan) do |app, _fork, _made|
        app.usp_fields!(host.base_url, gate.code)
        app.usp_pull_check!
        app.usp_pull_stage.should eq("related")
        with_test_db do |other|
          other_notes = Burl::Notes.new(other.db)
          app.usp_open!(other_notes, other)
          app.usp_pull_fetch!
          app.usp_pull_stage.should eq("ask")
          Dir.exists?(File.join(File.dirname(other.path), ".pulls")).should be_false
        end
      end
    end
  end

  it "runs one transfer at a time: no Send check while a pull is fetching" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app = Burl::UI::App.new(notes, db)
      app.usp_fields!("http://127.0.0.1:1", "123456")
      app.usp_pull_fetching!
      app.send_check!
      app.usp_send_stage.should eq("ask")
      # Nothing was asked, so there is no refusal either.
      app.usp_send_error.should be_nil
      app.usp_pull_stage.should eq("fetching")
    end
  end

  # A row in the list shows a key. Pull and Send from that row go on only
  # with a host that proves it.
  it "stops Pull and Send when the host at a picked row's address proves another key" do
    usp_home do |home, host, gate, plan|
      usp_fork_app(home, plan) do |app, _fork, _made|
        app.usp_fields!(host.base_url, gate.code)
        app.usp_listed!(host.base_url, Burl::Serve::HostKeyPair.generate.fingerprint)
        app.usp_pull_check!
        app.usp_pull_error.should eq("#{host.base_url} is not nixos. Nothing was fetched.")
        app.usp_pull_stage.should eq("ask")
        app.send_check!
        app.usp_send_error.should eq("#{host.base_url} is not nixos. Nothing was sent.")
        app.usp_send_stage.should eq("ask")
      end
    end
  end

  it "control: goes on when the host at a picked row's address proves the row's key" do
    usp_home do |home, host, gate, plan|
      usp_fork_app(home, plan) do |app, _fork, _made|
        app.usp_fields!(host.base_url, gate.code)
        app.usp_listed!(host.base_url, host.host_key.pair.fingerprint)
        app.usp_pull_check!
        app.usp_pull_error.should be_nil
        app.usp_pull_stage.should eq("related")
        app.send_check!
        app.usp_send_error.should be_nil
        app.usp_send_stage.should eq("related")
      end
    end
  end
end
