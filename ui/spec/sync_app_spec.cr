require "./spec_helper"
require "../src/burl_ui/*"
# `IdentityAppSpecAgent`, a real OpenSSH agent in a scratch HOME.
require "./identity_app_spec"

# Sync in the footer (plan 411, SLICE SYNCBUTTON): one click pulls from a
# paired computer, merges, and sends, against a real `Serve::Host` on
# loopback and a real ssh-agent. Helpers are prefixed `syn_`: every ui spec
# shares one binary.

class Burl::UI::App
  property syn_after_merge : Proc(Nil)? = nil

  private def merge_copy!(request : QueuedImport) : Burl::Import::Result
    previous_def.tap { @syn_after_merge.try(&.call) }
  end

  def syn_jobs=(jobs : Jobs) : Nil
    @jobs = jobs
  end

  # One frame's part in a sync, as `#update` runs it.
  def syn_frame! : Nil
    @elapsed += HELD_PROBE_SECONDS
    Burl::WriteTransaction.with_busy_timeout(0) do
      drain_queue!
      tend_sync!
    end
  end

  def syn_run_action! : Nil
    @actions["sync"].call
  end

  # Clicks, then runs frames until the sync is over.
  def syn_sync! : String
    @actions["sync"].call
    syn_finish!
  end

  def syn_finish! : String
    deadline = Time.instant + 30.seconds
    while sync_running?
      raise "the sync never ended" if Time.instant > deadline
      sleep 5.milliseconds
      syn_frame!
    end
    @link_status.to_s
  end

  def syn_label : String?
    forget_sync_target!
    sync_label
  end

  def syn_target! : Burl::Serve::SyncRecord::Entry
    forget_sync_target!
    sync_target.not_nil!
  end

  def syn_type_in_body!(id : Int64, text : String) : Nil
    @tree.select_item(id)
    sync_body_to_selection!
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  # Opens a note in nav, and with the caret in it.
  def syn_select!(id : Int64) : Nil
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def syn_edit!(id : Int64) : Nil
    syn_select!(id)
    @actions["edit-body"].call
  end

  # The open note as the editor and the tree hold it, and the mode.
  def syn_shown : {String, String?, Mode}
    {@body_editor.text, @tree.selected_row.try(&.item.body), @mode}
  end

  def syn_open_serve! : {String?, String?, String}
    @actions["serve"].call
    {@pull_error, @send_error, @pull_url_field.text}
  end

  def syn_close_panel! : Nil
    @actions["escape"].call
  end

  # A real press on the footer's Sync, in a window of a real size.
  def syn_press_sync! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(INITIAL_TREE_PANE_WIDTH)
    forget_sync_target!
    x, y, w, h = footer_sync_bounds || raise "Sync is not on the footer"
    scripted_click(x + w // 2, y + h // 2)
  end
end

# An arrival waiting in `pair`'s window: a copy of its notebook wrote Plan's
# first line, and so did the window's own.
private def syn_arrival!(pair : SynPair) : Nil
  path = File.join(pair.dir, "arrival.burl")
  pair.db.save
  pair.db.publish_copy_to(path)
  copy = Burl::Database.open(path)
  syn_type(copy, 0, "the copy's first")
  copy.close
  syn_type(pair.db, 0, "this one's first")
  pair.app.preview_copy!(path)
  pair.app.apply_merge_preview!
end

# The queue file's own sync runs at once.
private class SynJobs < Burl::UI::Jobs
  def submit(name : String, &work : -> Proc(Nil)) : Nil
    return work.call.call if name == Burl::UI::App::QUEUE_SYNC_JOB
    super(name, &work)
  end
end

record SynPair, app : Burl::UI::App, db : Burl::Database, home : Burl::Database,
  host : Burl::Serve::Host, store : Burl::Identity::Store, me : Burl::Identity::Root,
  root : Burl::Identity::Root, dir : String do
  def paired! : Nil
    app.sync_record.used!(db.path, root.fingerprint, "Studio Mac", host.base_url)
  end
end

private def syn_key(agent : IdentityAppSpecAgent, name : String) : Burl::Identity::Root
  path = File.join(agent.dir, ".ssh", "#{name}_ed25519")
  agent.ssh("ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-C", name, "-f", path])
  agent.ssh("ssh-add", [path])
  Burl::Identity::Root.from_pub("#{path}.pub", name).not_nil!
end

private def syn_id(db : Burl::Database) : Int64
  db.db.query_one("SELECT id FROM notes WHERE title = 'Plan'", as: Int64)
end

private def syn_body(db : Burl::Database) : String
  db.db.query_one("SELECT body FROM notes WHERE title = 'Plan'", as: String)
end

# Types over line `at` of Plan, which keeps its id.
private def syn_type(db : Burl::Database, at : Int32, text : String) : Nil
  id = syn_id(db)
  lines = db.db.query_all("SELECT stable_id, text FROM blocks WHERE note_id = ? ORDER BY ordinal", id,
    as: {String, String}).map { |(sid, was)| {sid.as(String?), was} }
  lines[at] = {lines[at][0], text}
  Burl::Notes.new(db.db).set_body_lines(id, lines)
  db.save
end

# A window on a copy of home's notebook, linked with home both ways, with
# home's host key kept under its root, as a pairing leaves them. The sync
# record is the example's to write (`SynPair#paired!`).
def syn_pair(receive : Bool = true, &)
  agent = IdentityAppSpecAgent.new
  saved = {"HOME", "XDG_CONFIG_HOME", "BURL_UI_SETTINGS", "BURL_HOSTNAME"}.map { |k| {k, ENV[k]?} }
  saved_identity, saved_process = Burl::Attribution.identity, Burl::Attribution.process
  ENV["HOME"] = agent.dir
  ENV["XDG_CONFIG_HOME"] = File.join(agent.dir, "xdg")
  ENV["BURL_UI_SETTINGS"] = File.join(agent.dir, "settings.json")
  ENV["BURL_HOSTNAME"] = "travel-laptop"
  store = Burl::Identity::Store.new(File.join(agent.dir, "config"), agent.socket)
  Burl::Attribution.identity = store
  Burl::Attribution.process = Burl::Attribution.person("ui")
  begin
    me, root = syn_key(agent, "travel-laptop"), syn_key(agent, "studio")
    store.update! { |c| c.global = me }
    with_test_db do |home|
      Burl::Notes.new(home.db).create(nil, "Plan", body: "first\nshared\nlast")
      Burl::WriteTransaction.open(home.db) do |conn|
        [me, root].each { |key| Burl::Identity.record_root!(conn, key) }
      end
      Burl::Identity::Link.sign_half!(home.db, store.signer(me), root.fingerprint)
      Burl::Identity::Link.sign_half!(home.db, store.signer(root), me.fingerprint)
      home.save
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: receive,
        home_root: -> { root.as(Burl::Identity::Root?) })
      host.host_statement = Burl::Serve::HostStatement::Held.new(root.fingerprint,
        Burl::Serve::HostStatement.make(store.signer(root), host.host_key.pair, Time.utc.to_unix))
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      with_test_dir do |dir|
        path = File.join(dir, "copy.burl")
        home.publish_snapshot_to(path)
        db = Burl::Database.open(path)
        app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
        app.action_failure_io = IO::Memory.new
        app.syn_jobs = SynJobs.new
        begin
          met = Burl::Serve::Client.identify(host.base_url, gate.code)
          Burl::Serve::KnownHosts.check!(host.base_url, host.host_key.pair.fingerprint)
          Burl::Serve::KnownHostKeys.meet!(host.base_url, met, root)
          yield SynPair.new(app, db, home, host, store, me, root, dir)
        ensure
          app.close_database!
          host.close rescue nil # an example may have closed it
        end
      end
    end
  ensure
    Burl::Attribution.identity = saved_identity
    Burl::Attribution.process = saved_process
    saved.each { |(k, v)| v ? (ENV[k] = v) : ENV.delete(k) }
    agent.close
  end
end

private alias SynEnded = Burl::Serve::SyncRecord::Ended

describe "Sync in the footer (plan 411, SYNCBUTTON)" do
  it "is there only with a linked computer this notebook has an address for" do
    syn_pair do |pair|
      # Linked, and no address: that computer connects to this one.
      pair.app.syn_label.should be_nil
      # An address, and not linked.
      pair.app.sync_record.used!(pair.db.path, "SHA256:somebody", "Somebody", pair.host.base_url)
      pair.app.syn_label.should be_nil
      pair.paired!
      pair.app.syn_label.should eq("Sync")
    end
  end

  it "learns the computer from a Pull or a Send that signed, and nothing from a typed code" do
    syn_pair do |pair|
      from = pair.app.transfer_from("#{pair.host.base_url}/n/plans/").not_nil!
      pair.app.note_signed_sync!("123456", from)
      pair.app.syn_label.should be_nil
      signed = pair.app.pair_signed_credential(pair.host.base_url).not_nil!
      pair.app.note_signed_sync!(signed, from)
      target = pair.app.syn_target!
      {target.computer, target.url}.should eq({pair.root.fingerprint, "#{pair.host.base_url}/n/plans/"})
    end
  end

  it "brings their changes in and sends this one's, and says how many" do
    syn_pair do |pair|
      pair.paired!
      syn_type(pair.home, 0, "first, from home")
      syn_type(pair.db, 2, "last, from here")
      pair.app.paired_computer(pair.host.base_url, fresh: true).not_nil!.synced?.should be_false
      said = pair.app.syn_sync!
      # Its row in Serve reads "trusted", as after a Pull or a Send.
      pair.app.paired_computer(pair.host.base_url, fresh: true).not_nil!.synced?.should be_true
      said.should match(/\ASynced with Studio Mac at \d\d:\d\d: 1 change came in, 1 sent\z/)
      both = "first, from home\nshared\nlast, from here"
      syn_body(pair.db).should eq(both)
      syn_body(pair.home).should eq(both)
      pair.app.syn_label.should eq("Sync")
      pair.app.syn_target!.ended.should eq(SynEnded::Whole)
      # The copy it fetched is gone.
      Dir.glob(File.join(pair.dir, ".pulls", "*")).should be_empty

      pair.app.syn_sync!.should match(/: no changes\z/)
    end
  end

  {Burl::UI::App::Mode::Tree, Burl::UI::App::Mode::EditBody}.each do |mode|
    it "shows the line that came in, in the note that is open in #{mode}" do
      syn_pair do |pair|
        pair.paired!
        syn_type(pair.home, 0, "first, from home")
        mode.tree? ? pair.app.syn_select!(syn_id(pair.db)) : pair.app.syn_edit!(syn_id(pair.db))
        pair.app.syn_shown.should eq({"first\nshared\nlast", "first\nshared\nlast", mode}) # the fixture fired
        pair.app.syn_sync!
        both = "first, from home\nshared\nlast"
        pair.app.syn_shown.should eq({both, both, mode})
      end
    end
  end

  it "sends what was typed and not saved yet" do
    syn_pair do |pair|
      pair.paired!
      syn_type(pair.home, 2, "last, from home")
      pair.app.syn_type_in_body!(syn_id(pair.db), "typed ")
      pair.app.syn_sync!.should contain("1 change came in, 1 sent")
      syn_body(pair.home).should eq("typed first\nshared\nlast, from home")
    end
  end

  it "sends nothing while clashes wait, says so, and sends once they are answered" do
    syn_pair do |pair|
      pair.paired!
      syn_type(pair.home, 0, "first, from home")
      syn_type(pair.home, 1, "as home wrote it")
      syn_type(pair.db, 1, "as this one wrote it")
      theirs = pair.home.merkle.root_hash
      pair.app.syn_sync!.should eq("Studio Mac: 1 change applied, 1 waits for you  [ Proposals ]  Yours are sent after you answer.")
      pair.home.merkle.root_hash.should eq(theirs)
      syn_body(pair.db).should eq("first, from home\nas this one wrote it\nlast")
      pair.app.syn_label.should eq("Sync !")

      pair.db.resolve_conflict!(pair.db.pending_conflicts.first.id, Burl::Conflicts::Resolution::Mine)
      pair.db.save
      pair.app.syn_sync!.should start_with("Synced with Studio Mac at ")
      syn_body(pair.home).should eq("first, from home\nas this one wrote it\nlast")
      pair.app.syn_label.should eq("Sync")
    end
  end

  it "says that half was done when they take no changes, and Serve says why" do
    syn_pair(receive: false) do |pair|
      pair.paired!
      syn_type(pair.home, 0, "first, from home")
      syn_type(pair.db, 2, "last, from here")
      pair.app.syn_sync!.should eq("Got their changes. Yours were not sent. Open Serve for details.")
      syn_body(pair.db).should eq("first, from home\nshared\nlast, from here")
      syn_body(pair.home).should eq("first, from home\nshared\nlast")
      pair.app.syn_label.should eq("Sync !")
      pull, send, url = pair.app.syn_open_serve!
      pull.should be_nil
      send.not_nil!.should contain("it is not taking changes. Nothing was sent.")
      url.should eq(pair.host.base_url)
    end
  end

  it "says that it did not finish when they do not answer, changes nothing, and Serve says why" do
    syn_pair do |pair|
      pair.paired!
      syn_type(pair.db, 2, "last, from here")
      before = pair.db.merkle.root_hash
      pair.host.close
      pair.app.syn_sync!.should eq("Sync did not finish. Open Serve for details.")
      pair.db.merkle.root_hash.should eq(before)
      pair.app.syn_label.should eq("Sync !")
      # Kept for the next window on this notebook.
      pair.app.sync_record.computers(pair.db.path).first.ended.should eq(SynEnded::Failed)
      pull, send, _url = pair.app.syn_open_serve!
      pull.not_nil!.should_not be_empty
      send.should be_nil
    end
  end

  # From an update of this computer until a code is typed there once.
  it "does not finish at a computer known by its old key alone, and Serve asks for a code" do
    syn_pair do |pair|
      pair.paired!
      syn_type(pair.home, 0, "first, from home")
      File.delete?(Burl::Serve::KnownHosts.path)
      File.delete?(Burl::Serve::KnownHostKeys.path)
      Burl::Serve::KnownHosts.check!(pair.host.base_url, pair.host.host_key.fingerprint)
      before = pair.db.merkle.root_hash
      pair.app.syn_label.should eq("Sync")
      pair.app.syn_sync!.should eq("Sync did not finish. Open Serve for details.")
      pair.db.merkle.root_hash.should eq(before)
      pull, _send, url = pair.app.syn_open_serve!
      pull.should eq("a host address and a code are both required")
      url.should eq(pair.host.base_url)
    end
  end

  it "does not finish at a computer that has not updated burl, and Serve says to update it" do
    syn_pair do |pair|
      asked = [] of String
      older = StandIn.older { |context| asked << context.request.path; context.response.status_code = 404 }
      port = older.bind_tcp("127.0.0.1", 0).port
      spawn { older.listen }
      Fiber.yield
      begin
        pair.app.sync_record.used!(pair.db.path, pair.root.fingerprint, "Studio Mac", "http://127.0.0.1:#{port}")
        before = pair.db.merkle.root_hash
        pair.app.syn_sync!.should eq("Sync did not finish. Open Serve for details.")
        pair.db.merkle.root_hash.should eq(before)
        asked.should be_empty
        pull, _send, _url = pair.app.syn_open_serve!
        pull.should eq(Burl::Serve::Client.sync_needs_update("127.0.0.1"))
      ensure
        older.close
      end
    end
  end

  # The merge can bring in that this computer's key was ended.
  it "signs and sends nothing to a computer whose key the merge ended" do
    syn_pair do |pair|
      pair.paired!
      syn_type(pair.home, 0, "first, from home")
      syn_type(pair.db, 2, "last, from here")
      pair.app.syn_after_merge = -> do
        notebook = Burl::Identity::Link.notebook_of(pair.db.db).not_nil!
        ended = pair.store.signer(pair.me).sign(
          Burl::Identity::Link.revocation_statement(notebook, pair.me.fingerprint, pair.root.fingerprint))
        Burl::WriteTransaction.open(pair.db.db) do |conn|
          Burl::Identity::Link.store_revocation!(conn, pair.me.fingerprint, pair.root.fingerprint, ended)
        end
        nil
      end
      pair.app.syn_sync!.should eq("Got their changes. Yours were not sent. Open Serve for details.")
      syn_body(pair.home).should eq("first, from home\nshared\nlast")
      # Stopped for want of a signature, before that computer was asked.
      pair.app.sync_record.computers(pair.db.path).first.cause.should eq(Burl::UI::App::SYNC_NO_SIGNATURE)
      pair.app.syn_label.should be_nil
    end
  end

  it "waits its turn in the queue while another process holds the notebook, then does both halves" do
    syn_pair do |pair|
      pair.paired!
      syn_type(pair.home, 0, "first, from home")
      syn_type(pair.db, 2, "last, from here")
      DB.open("sqlite3://#{URI.encode_path(pair.db.path)}") do |other|
        other.using_connection do |lock|
          lock.exec "BEGIN IMMEDIATE"
          pair.app.syn_run_action!
          200.times { sleep 5.milliseconds; pair.app.syn_frame! }
          pair.app.sync_running?.should be_true
          queue = Burl::WriteQueue.read(Burl::WriteQueue.path_for(pair.db.path))
          queue.lines.map(&.kind).should eq(["action"])
          syn_body(pair.db).should eq("first\nshared\nlast, from here")
          lock.exec "ROLLBACK"
        end
      end
      pair.app.syn_finish!.should contain("1 change came in, 1 sent")
      syn_body(pair.home).should eq("first, from home\nshared\nlast, from here")
    end
  end

  it "merges once an open panel is closed, and not under it" do
    syn_pair do |pair|
      pair.paired!
      syn_type(pair.home, 0, "first, from home")
      pair.app.syn_run_action!
      pair.app.syn_open_serve!
      100.times { sleep 5.milliseconds; pair.app.syn_frame! }
      pair.app.sync_running?.should be_true
      syn_body(pair.db).should eq("first\nshared\nlast")
      pair.app.syn_close_panel!
      pair.app.syn_finish!.should contain("1 change came in, 0 sent")
      syn_body(pair.db).should eq("first, from home\nshared\nlast")
    end
  end

  it "runs to its end from a press on the footer's Sync with Proposals open" do
    syn_pair do |pair|
      pair.paired!
      syn_arrival!(pair)
      syn_type(pair.home, 2, "last, from home")
      pair.app.open_proposals!
      pair.app.syn_mode.should eq(Burl::UI::App::Mode::Proposals) # the fixture fired
      pair.app.syn_press_sync!
      pair.app.sync_running?.should be_true
      # No other press: frames alone carry it to its end.
      pair.app.syn_finish!
      syn_body(pair.db).should eq("this one's first\nshared\nlast, from home")
      pair.app.syn_mode.should eq(Burl::UI::App::Mode::Tree)
    end
  end
end

describe "Burl::UI::Footer's words for a sync (plan 411)" do
  it "says what moved each way, and leaves out a count that is not known" do
    footer = Burl::UI::Footer
    footer.sync_done("Studio Mac", "14:32", 7, 3).should eq("Synced with Studio Mac at 14:32: 7 changes came in, 3 sent")
    footer.sync_done("Studio Mac", "14:32", 1, nil).should eq("Synced with Studio Mac at 14:32: 1 change came in, yours were sent")
    footer.sync_done("Studio Mac", "14:32", 0, 0).should eq("Synced with Studio Mac at 14:32: no changes")
    footer.sync_waits("Studio Mac", 7, 2).should eq("Studio Mac: 7 changes applied, 2 wait for you  [ Proposals ]  Yours are sent after you answer.")
  end

  # REVIEW 3054: the line also says what the sync did to whose trust.
  it "says a trust change after the line, and counts more than one" do
    footer = Burl::UI::Footer
    line = footer.sync_done("studio-mac", "14:32", 2, nil)
    held = Burl::Identity::TrustChanges::Change.new("Dana", "1YRW...8LM", false, false, nil, "trusted", "studio-mac")
    seen = Burl::Identity::TrustChanges::Change.new("Dana", "1YRW...8LM", true, false, nil, "trusted", "studio-mac")
    agent = Burl::Identity::TrustChanges::Change.new("lane-a", "9abc...xyz", false, true, nil, "guidance", "studio-mac")
    footer.sync_with_trust(line, [] of Burl::Identity::TrustChanges::Change).should eq(line)
    footer.sync_with_trust(line, [held]).should eq("#{line}. Trust: Dana trusted by studio-mac.")
    footer.sync_with_trust(line, [seen]).should eq(%(#{line}. Trust: "Dana" 1YRW...8LM trusted by studio-mac.))
    footer.sync_with_trust(line, [seen], named: false).should eq("#{line}. Trust: 1YRW...8LM trusted by studio-mac.")
    footer.sync_with_trust(line, [held, seen, held]).should eq("#{line}. Trust: 3 people changed, see Identity.")
    footer.sync_with_trust(line, [held, agent]).should eq("#{line}. Trust: 2 changes, see Identity.")
  end

  it "says the trust change when the sync waits for answers, and when their half landed and yours was not sent" do
    footer = Burl::UI::Footer
    held = [Burl::Identity::TrustChanges::Change.new("Dana", "1YRW...8LM", false, false, nil, "trusted", "studio-mac")]
    none = [] of Burl::Identity::TrustChanges::Change
    footer.sync_ended(Burl::Serve::SyncRecord::Ended::Waits, "studio-mac", "14:32", 7, 0, 2, held).should eq({
      "studio-mac: 7 changes applied, 2 wait for you  [ Proposals ]  Yours are sent after you answer. Trust: Dana trusted by studio-mac.", nil, false,
    })
    footer.sync_ended(Burl::Serve::SyncRecord::Ended::Half, "studio-mac", "14:32", 7, 0, 0, held).should eq({
      "Got their changes. Yours were not sent. Open Serve for details. Trust: Dana trusted by studio-mac.", nil, true,
    })
    footer.sync_ended(Burl::Serve::SyncRecord::Ended::Whole, "studio-mac", "14:32", 7, 3, 0, held).should eq({
      "Synced with studio-mac at 14:32: 7 changes came in, 3 sent. Trust: Dana trusted by studio-mac.", nil, false,
    })
    # With no trust change each line is as it was.
    footer.sync_ended(Burl::Serve::SyncRecord::Ended::Waits, "studio-mac", "14:32", 7, 0, 2, none)[0].should eq(footer.sync_waits("studio-mac", 7, 2))
    footer.sync_ended(Burl::Serve::SyncRecord::Ended::Half, "studio-mac", "14:32", 7, 0, 0, none).should eq({Burl::UI::Footer::SYNC_HALF, nil, true})
  end
end

# Serve shows the computers this notebook syncs with (plan 411, SLICE
# SERVELAST).
class Burl::UI::App
  def syn_address : String
    @pull_url_field.text
  end

  def syn_address=(text : String) : Nil
    @pull_url_field.set(text)
  end

  def syn_focus : String
    @pull_focus
  end

  def syn_no_code : String?
    serve_no_code_line
  end

  # The same row picked, a code typed, and Pair pressed.
  def syn_pair_from_row!(url : String, key : String, code : String) : String?
    syn_list_row!(url, key)
    @pull_code_field.set(code)
    pair_start!
    @pair_error
  end

  # Lists one row at `url` that shows the new key `key`, and clicks it.
  def syn_list_row!(url : String, key : String) : Nil
    at = URI.parse(url)
    row = Burl::Discovery::Listing::Row.new("Studio Mac", at.host.not_nil!, at.host.not_nil!, at.port.not_nil!.to_u16,
      Burl::Discovery::Listing::Sources::Lan, new_fingerprint: key, synced_at: Time.utc, moved_from: "10.0.0.1:7373")
    use_discovery_source!(Burl::Discovery::FakeListing.new(Burl::Discovery::Listing::Snapshot.new(
      Burl::Discovery::Listing::State::Listed, [row], taken_at: Time.utc)))
    disc_choose!(0)
  end

  # The time the Computers list gives the remembered computer at `url`,
  # read from the record now.
  def syn_row_time(url : String, now : Time) : String?
    forget_sync_target!
    at = URI.parse(url)
    disc_when(Burl::Discovery::Listing::Row.new("Studio Mac", at.host.not_nil!, at.host.not_nil!, at.port.not_nil!.to_u16,
      Burl::Discovery::Listing::Sources::Lan, synced_at: now, url: url), now)
  end

  # What Send, Pair and Sync each say for `ex` at `url`.
  def syn_said_for(url : String, ex : Exception) : Array(String)
    [send_failure_text(url, ex), pair_failure_text(url, ex), sync_get_failure(url, ex)]
  end

  # A row at `url` that shows the new key `key`, picked, and Pull's check run.
  def syn_pick_moved!(url : String, key : String, code : String = "") : String?
    syn_list_row!(url, key)
    @pull_code_field.set(code) unless code.empty?
    pull_check!
    @pull_error
  end
end

describe "Serve's computers (plan 411, SERVELAST)" do
  it "fills the last one's whole address and puts the cursor in the code field" do
    syn_pair do |pair|
      url = "#{pair.host.base_url}/n/plans"
      pair.app.sync_record.used!(pair.db.path, pair.root.fingerprint, "Studio Mac", url)
      pair.app.syn_open_serve!
      pair.app.syn_address.should eq(url)
      pair.app.syn_focus.should eq("code")
      pair.app.disc_remembered.map(&.name).should eq(["Studio Mac"])
      pair.app.syn_no_code.should eq("No code needed: Studio Mac is linked.")
    end
  end

  it "leaves a typed address alone, and says nothing of it" do
    syn_pair do |pair|
      pair.paired!
      pair.app.syn_address = "10.0.0.9:7373"
      pair.app.syn_open_serve!
      pair.app.syn_address.should eq("10.0.0.9:7373")
      pair.app.syn_no_code.should be_nil
    end
  end

  it "lists no computer this notebook is not linked with, and fills nothing" do
    syn_pair do |pair|
      pair.app.sync_record.used!(pair.db.path, "SHA256:somebody", "Somebody", pair.host.base_url)
      pair.app.syn_open_serve!
      pair.app.disc_remembered.should be_empty
      pair.app.syn_address.should be_empty
    end
  end

  it "does not list a computer whose link has ended" do
    syn_pair do |pair|
      pair.paired!
      notebook = Burl::Identity::Link.notebook_of(pair.db.db).not_nil!
      ended = pair.store.signer(pair.me).sign(
        Burl::Identity::Link.revocation_statement(notebook, pair.me.fingerprint, pair.root.fingerprint))
      Burl::WriteTransaction.open(pair.db.db) do |conn|
        Burl::Identity::Link.store_revocation!(conn, pair.me.fingerprint, pair.root.fingerprint, ended)
      end
      pair.app.syn_open_serve!
      pair.app.disc_remembered.should be_empty
      pair.app.syn_address.should be_empty
    end
  end
end

# What the computer at an address is to this notebook (REVIEW 2414).
class Burl::UI::App
  def syn_say! : String?
    pair_message_here
  end

  # Starts a Pull, a Send or a Sync at `url`, which goes on by itself.
  def syn_begin!(which : String, url : String) : Nil
    @pull_url_field.set(url)
    @pull_code_field.set("")
    case which
    when "Sync" then @actions["sync"].call
    when "Pull" then pull_check!; pull_fetch!
    else             send_check!; send_now!
    end
    raise "#{which} did not start: #{@pull_error || @send_error}" unless transfer_running?
  end

  # Waits for its end, without a frame that would act on it.
  def syn_wait!(which : String) : Nil
    return if which == "Sync" && syn_finish!
    deadline = Time.instant + 20.seconds
    until which == "Pull" ? @pull_done : @send_done
      raise "#{which} never ended" if Time.instant > deadline
      sleep 5.milliseconds
    end
  end

  def syn_mode : Mode
    @mode
  end

  def syn_check!(url : String, code : String = "") : String?
    @pull_url_field.set(url)
    @pull_code_field.set(code)
    pull_check!
    @pull_error
  end

  def syn_stage : String
    @pull_stage
  end

  def syn_code : String
    @pull_code_field.text
  end

  def syn_pair!(url : String, code : String = "") : String?
    @pull_url_field.set(url)
    @pull_code_field.set(code)
    pair_start!
    @pair_error
  end

  # Types the word burl asks for, waits for the answer and applies it, with
  # `between` run while the request waits.
  def syn_pair_through!(root : Burl::Identity::Root, & : -> Nil) : Nil
    pair_check!(Burl::Identity::Words.list(root.fingerprint).not_nil![pair_checking.not_nil!.position])
    yield
    deadline = Time.instant + 10.seconds
    until @pair_answer
      raise "no answer to the pair request" if Time.instant > deadline
      sleep 20.milliseconds
    end
    update_pair!
  end

  def syn_finish_pull! : Nil
    deadline = Time.instant + 20.seconds
    until @pull_done
      raise "the pull never finished" if Time.instant > deadline
      sleep 5.milliseconds
    end
    pull_handoff?
  end

  def syn_open_other!(db : Burl::Database) : Nil
    reset_to!(Burl::Notes.new(db.db), db)
    end_notebook_swap!
  end
end

private def syn_row(url : String, key : String?, moved_from : String? = nil) : Burl::Discovery::Listing::Row
  at = URI.parse(url)
  Burl::Discovery::Listing::Row.new("Studio Mac", at.host.not_nil!, at.host.not_nil!, at.port.not_nil!.to_u16,
    Burl::Discovery::Listing::Sources::Lan, path: at.path, new_fingerprint: key, moved_from: moved_from)
end

# Takes the link out of both notebooks, so that Pair has something to do.
private def syn_unlink(pair : SynPair) : Nil
  {pair.db, pair.home}.each(&.db.exec("DELETE FROM cross_signatures"))
end

describe "What a computer is to this notebook (REVIEW 2414)" do
  it "is paired and not yet synced, then synced, and still so in a window opened later" do
    syn_pair do |pair|
      url = pair.host.base_url
      key = pair.host.host_key.pair.fingerprint
      pair.app.paired_computer(url, fresh: true).should be_nil
      pair.paired!
      pair.app.paired_computer(url, fresh: true).not_nil!.synced?.should be_false
      pair.app.paired_row(syn_row(url, key)).not_nil!.synced?.should be_false
      pair.app.syn_sync!
      later = Burl::UI::App.new(Burl::Notes.new(pair.db.db), pair.db)
      later.paired_row(syn_row(url, key)).not_nil!.synced?.should be_true
    end
  end

  it "is a row only with the kept key, at the paired address and path, and not moved" do
    syn_pair do |pair|
      url = pair.host.base_url
      key = pair.host.host_key.pair.fingerprint
      other = Burl::Serve::HostKeyPair.generate.fingerprint
      pair.paired!
      pair.app.syn_sync!
      pair.app.paired_row(syn_row(url, key)).should_not be_nil
      pair.app.paired_row(syn_row(url, other)).should be_nil
      pair.app.paired_row(syn_row(url, nil)).should be_nil
      pair.app.paired_row(syn_row(url, key, moved_from: "10.0.0.1:7373")).should be_nil
      pair.app.paired_row(syn_row("#{url}/n/other/", key)).should be_nil
      pair.app.paired_row(syn_row("http://127.0.0.2:#{URI.parse(url).port}", key)).should be_nil
    end
  end

  it "is not green for a sync made with another key than the one kept now" do
    syn_pair do |pair|
      pair.app.sync_record.signed!(pair.db.path, pair.root.fingerprint, "Studio Mac", pair.host.base_url,
        Burl::Serve::HostKeyPair.generate.fingerprint)
      pair.app.paired_computer(pair.host.base_url, fresh: true).not_nil!.synced?.should be_false
    end
  end

  it "signs at a paired computer though a code is typed, and uses the code at another notebook of its address" do
    syn_pair do |pair|
      pair.paired!
      pair.app.syn_check!(pair.host.base_url, "000000").should be_nil
      pair.app.syn_stage.should eq("related")
      pair.host.signed_seen(pair.me.fingerprint).should_not be_nil
      pair.app.serve_credential("#{pair.host.base_url}/n/other/", "123456").should eq("123456")
    end
  end

  it "sends nothing for Pair, and says so, with a code and without one" do
    syn_pair do |pair|
      pair.paired!
      {"", "123456"}.each do |code|
        pair.app.syn_pair!(pair.host.base_url, code).should be_nil
        pair.app.syn_say!.should eq("Already paired with Studio Mac. Nothing was sent. " \
                                    "Pull and Send sign for this file, so the code is not used.")
        pair.app.pair_stage.should eq("ask")
      end
      pair.host.pair_requests.should be_empty
      pair.host.signed_seen(pair.me.fingerprint).should be_nil
    end
  end

  it "takes a code and Pair again once that computer says it does not know the pairing" do
    syn_pair do |pair|
      pair.paired!
      pair.app.syn_sync!
      pair.home.db.exec("DELETE FROM cross_signatures")
      url = pair.host.base_url
      pair.app.syn_check!(url, "123456").to_s.should contain("it is not linked with this host")
      pair.app.paired_computer(url, fresh: true).should be_nil
      pair.app.paired_row(syn_row(url, pair.host.host_key.pair.fingerprint)).should be_nil
      # The code that was in the field stays there, for the next press.
      pair.app.syn_code.should eq("123456")
      pair.app.serve_credential(url, "123456").should eq("123456")

      # Another notebook opened, and this one again: read afresh.
      code = pair.host.gate.code
      pair.app.syn_check!(url, code).should be_nil
      pair.app.syn_stage.should eq("related")
      pair.app.syn_pair!(url, code).should be_nil
      pair.app.pair_checking.should_not be_nil
    end
  end

  it "stays paired at a computer that stopped this one" do
    syn_pair do |pair|
      pair.paired!
      stopped = Burl::Serve::Client::Stopped.new("the host answered 403: stopped", 403, "stopped", Burl::Serve::Host::REFUSED_STOPPED)
      stopped.answered_key = pair.host.host_key.pair.fingerprint
      signed = pair.app.serve_credential(pair.host.base_url, "").not_nil!
      from = pair.app.transfer_from(pair.host.base_url).not_nil!
      pair.app.paired_refusal(from, signed, stopped, "Pull").should be_nil
      pair.app.paired_computer(pair.host.base_url, fresh: true).should_not be_nil
    end
  end

  # That computer was set up anew: another key, and it knows no pairing.
  it "says the key changed, with the line to remove, and pairs again once it is removed" do
    syn_pair do |pair|
      pair.paired!
      pair.app.syn_sync!
      url = pair.host.base_url
      port = URI.parse(url).port.not_nil!
      pair.host.close
      pair.home.db.exec("DELETE FROM cross_signatures")
      gate = Burl::Serve::Gate.new
      anew = Burl::Serve::Host.new(pair.home, gate, log: nil, home_root: -> { pair.root.as(Burl::Identity::Root?) })
      anew.host_statement = Burl::Serve::HostStatement::Held.new(pair.root.fingerprint,
        Burl::Serve::HostStatement.make(pair.store.signer(pair.root), anew.host_key.pair, Time.utc.to_unix))
      anew.bind("127.0.0.1", port)
      spawn { anew.listen }
      Fiber.yield
      begin
        keys = Burl::Serve::KnownHostKeys.path
        said = pair.app.syn_check!(url, gate.code).to_s
        said.should contain("changed: kept #{pair.host.host_key.pair.fingerprint}, offered #{anew.host_key.pair.fingerprint}")
        said.should contain("remove the 127.0.0.1 line from #{keys}")
        # Not the computer that was paired: nothing opens for it.
        pair.app.paired_computer(url, fresh: true).should_not be_nil

        File.write(keys, File.read_lines(keys).reject(&.starts_with?("127.0.0.1 ")).join('\n'))
        pair.app.paired_computer(url, fresh: true).should be_nil
        left = pair.app.syn_check!(url, gate.code)
        if left
          # The older file has a line for it as well, and says so.
          left.should contain("remove the 127.0.0.1 line from #{Burl::Serve::KnownHosts.path}")
          known = Burl::Serve::KnownHosts.path
          File.write(known, File.read_lines(known).reject(&.starts_with?("127.0.0.1 ")).join('\n'))
          pair.app.syn_check!(url, gate.code).should be_nil
        end
        pair.app.syn_stage.should eq("related")
        pair.app.syn_pair!(url, gate.code).should be_nil
        pair.app.pair_checking.should_not be_nil
      ensure
        anew.close
      end
    end
  end
end

# A second notebook, linked with the same computer, at an address of its own
# unless `url` is given.
private def syn_second(pair : SynPair, url : String = "http://studio:7374/n/second/", &)
  path = File.join(pair.dir, "second.burl")
  pair.home.publish_snapshot_to(path)
  second = Burl::Database.open(path)
  begin
    pair.app.sync_record.used!(path, pair.root.fingerprint, "Studio Mac", url)
    yield second
  ensure
    pair.app.syn_open_other!(pair.db)
    second.close
  end
end

describe "A transfer that ends after another notebook was opened (REVIEW 2414)" do
  {"Pull", "Send", "Sync"}.each do |which|
    it "writes a #{which} down for the notebook it began in, and for no other" do
      syn_pair do |pair|
        pair.paired!
        syn_type(which == "Send" ? pair.db : pair.home, 0, "first, changed")
        syn_second(pair) do |second|
          before = pair.app.sync_record.computers(second.path)
          pair.app.syn_begin!(which, pair.host.base_url)
          pair.app.syn_open_other!(second)
          pair.app.syn_wait!(which)
          pair.app.sync_record.computers(second.path).should eq(before)
          began = pair.app.sync_record.computers(pair.db.path).first.signed.not_nil!
          {began.key, began.url}.should eq({pair.host.host_key.pair.fingerprint, pair.host.base_url})
        end
      end
    end
  end

  it "does not take the pairing from the notebook opened since, when it was refused as not linked" do
    syn_pair do |pair|
      pair.paired!
      syn_second(pair, pair.host.base_url) do |second|
        pair.home.db.exec("DELETE FROM cross_signatures")
        pair.app.syn_begin!("Sync", pair.host.base_url)
        pair.app.syn_open_other!(second)
        pair.app.syn_wait!("Sync")
        pair.app.paired_computer(pair.host.base_url, fresh: true).should_not be_nil
      end
    end
  end

  it "says and opens nothing for a first sync begun in the other notebook" do
    syn_pair do |pair|
      syn_unlink(pair)
      syn_type(pair.home, 0, "first, from home")
      url = pair.host.base_url
      pair.app.syn_pair!(url, pair.host.gate.code).should be_nil
      pair.app.syn_pair_through!(pair.root) { pair.host.accept_pair!(pair.host.pair_requests.first.id, pair.store.signer(pair.root)) }
      pair.app.syn_stage.should eq("fetching")
      syn_second(pair) do |second|
        pair.app.syn_open_other!(second)
        mode = pair.app.syn_mode
        pair.app.syn_say!.should be_nil
        pair.app.syn_finish_pull!
        {pair.app.syn_say!, pair.app.syn_stage, pair.app.syn_mode}.should eq({nil, "ask", mode})
        pair.app.sync_record.computers(pair.db.path).first.signed.should_not be_nil
      end
    end
  end

  it "forgets what a computer said of a pairing only for the address that finished" do
    syn_pair do |pair|
      pair.paired!
      url = pair.host.base_url
      signed = pair.app.serve_credential(url, "").not_nil!
      from = pair.app.transfer_from(url).not_nil!
      pair.home.db.exec("DELETE FROM cross_signatures")
      pair.app.syn_check!(url).should_not be_nil
      pair.app.note_signed_sync!(signed, from.copy_with(url: "#{url}/n/other/"))
      pair.paired!
      pair.app.paired_computer(url, fresh: true).should be_nil
      pair.app.note_signed_sync!(signed, from)
      pair.app.paired_computer(url, fresh: true).should_not be_nil
    end
  end
end

describe "The first sync after a pairing (REVIEW 2414)" do
  it "runs by itself once the other computer allows it, by signature, and then the row is synced" do
    syn_pair do |pair|
      syn_unlink(pair)
      syn_type(pair.home, 0, "first, from home")
      url = pair.host.base_url
      pair.app.syn_pair!(url, pair.host.gate.code).should be_nil
      pair.app.syn_pair_through!(pair.root) { pair.host.accept_pair!(pair.host.pair_requests.first.id, pair.store.signer(pair.root)) }
      pair.app.syn_say!.should eq("Paired with studio. Pulling from it by signature to finish pairing; nothing to press.")
      {pair.app.syn_code, pair.app.syn_stage}.should eq({"", "fetching"})
      pair.app.syn_finish_pull!
      pair.app.syn_say!.to_s.should match(/\APaired with studio, and synced at \d\d:\d\d\. Pull and Send sign from now on; no code needed\.\z/)
      pair.app.paired_computer(url, fresh: true).not_nil!.synced?.should be_true
      # It ends at the preview: nothing of theirs is in this notebook yet.
      syn_body(pair.db).should eq("first\nshared\nlast")
    end
  end

  it "does not run where the address was changed while it waited" do
    syn_pair do |pair|
      syn_unlink(pair)
      pair.app.syn_pair!(pair.host.base_url, pair.host.gate.code).should be_nil
      pair.app.syn_pair_through!(pair.root) do
        pair.host.accept_pair!(pair.host.pair_requests.first.id, pair.store.signer(pair.root))
        pair.app.syn_address = "10.0.0.9:7373"
      end
      pair.app.syn_say!.should eq("Pairing approved. Pull and Send now sign instead of asking for a code.")
      {pair.app.syn_address, pair.app.syn_stage}.should eq({"10.0.0.9:7373", "ask"})
      pair.app.paired_computer(pair.host.base_url, fresh: true).not_nil!.synced?.should be_false
    end
  end

  it "takes the answer for no other notebook than the one that asked" do
    syn_pair do |pair|
      syn_unlink(pair)
      pair.app.syn_pair!(pair.host.base_url, pair.host.gate.code).should be_nil
      with_test_db do |other|
        pair.app.syn_pair_through!(pair.root) do
          pair.host.accept_pair!(pair.host.pair_requests.first.id, pair.store.signer(pair.root))
          pair.app.syn_open_other!(other)
        end
        {pair.app.pair_stage, pair.app.syn_stage}.should eq({"ask", "ask"})
        other.db.scalar("SELECT count(*) FROM cross_signatures").should eq(0)
        pair.app.sync_record.computers(other.path).should be_empty
        pair.app.syn_open_other!(pair.db)
      end
    end
  end
end

# A paired Pull signs for itself, so it is the case with something to send.
describe "Pull from a moved computer's row (plan 411, SERVELAST)" do
  it "asks nothing of a host there that does not prove the key the row shows" do
    syn_pair do |pair|
      asked = [] of String
      other = Burl::Serve::HostKeyPair.generate
      stand = StandIn.on_channel(other) { |context| asked << context.request.path; context.response.status_code = 404 }
      port = stand.bind_tcp("127.0.0.2", 0).port
      spawn { stand.listen }
      Fiber.yield
      begin
        url = "http://127.0.0.2:#{port}"
        # Pinned, so a signed request would be made for this address.
        Burl::Serve::KnownHosts.check!(url, other.fingerprint)
        said = pair.app.syn_pick_moved!(url, pair.host.host_key.pair.fingerprint)
        said.should eq("#{url} is not Studio Mac. Nothing was fetched.")
        asked.should be_empty
      ensure
        stand.close
      end
    end
  end
end

# Yields a host on the channel under its own key, at its address, with the
# paths it was asked for.
private def syn_other_host(&)
  asked = [] of String
  other = Burl::Serve::HostKeyPair.generate
  stand = StandIn.on_channel(other) { |context| asked << context.request.path; context.response.status_code = 404 }
  port = stand.bind_tcp("127.0.0.2", 0).port
  spawn { stand.listen }
  Fiber.yield
  begin
    yield "http://127.0.0.2:#{port}", other.fingerprint, asked
  ensure
    stand.close
  end
end

describe "A changed key, as a window says it (plan 411, SERVELAST)" do
  it "is the sentence alone in Send, Pair and Sync" do
    syn_pair do |pair|
      changed = Burl::Serve::KnownHostKeys.changed("10.0.0.1", "v2:a", "v2:b", "known_hosts")
      pair.app.syn_said_for("http://10.0.0.1:7373", changed).should eq([changed.message] * 3)
    end
  end

  it "is the sentence alone in Pull" do
    syn_pair do |pair|
      url = "http://127.0.0.2:1"
      named = pair.host.host_key.pair.fingerprint
      kept = Burl::Serve::HostKeyPair.generate.fingerprint
      Burl::Serve::KnownHosts.check!(url, kept)
      said = pair.app.syn_pick_moved!(url, named, "123456")
      said.should eq(Burl::Serve::KnownHostKeys.changed("127.0.0.2", kept, named, Burl::Serve::KnownHosts.path).message)
    end
  end
end

describe "Pair from a row that shows a new key (plan 411, SERVELAST)" do
  it "sends no code to a host there that does not prove that key" do
    syn_pair do |pair|
      syn_other_host do |url, _own, asked|
        said = pair.app.syn_pair_from_row!(url, pair.host.host_key.pair.fingerprint, "123456")
        said.should eq("#{url} is not Studio Mac. Nothing was sent.")
        asked.should be_empty
        Burl::Serve::KnownHosts.fingerprint_for("127.0.0.2").should be_nil
      end
    end
  end

  it "sends no code where the key kept for the address is not the row's" do
    syn_pair do |pair|
      syn_other_host do |url, own, asked|
        Burl::Serve::KnownHosts.check!(url, own)
        named = pair.host.host_key.pair.fingerprint
        said = pair.app.syn_pair_from_row!(url, named, "123456")
        changed = Burl::Serve::KnownHostKeys.changed("127.0.0.2", own, named, Burl::Serve::KnownHosts.path)
        said.should eq(changed.message)
        asked.should be_empty
      end
    end
  end

  it "control: asks the host that does prove it" do
    syn_pair do |pair|
      syn_other_host do |url, own, asked|
        pair.app.syn_pair_from_row!(url, own, "123456")
        asked.should_not be_empty
      end
    end
  end
end

describe "The time on a paired computer's row" do
  it "is when it was paired until a signed sync has finished, and then when that sync did" do
    syn_pair do |pair|
      url = pair.host.base_url
      now = Time.utc(2026, 12, 23, 18, 0)
      pair.app.sync_record.used!(pair.db.path, pair.root.fingerprint, "Studio Mac", url, Time.utc(2026, 12, 19, 12, 0))
      pair.app.syn_row_time(url, now).should eq("paired Dec 19")
      # A sync that did not finish is neither.
      entry = pair.app.sync_record.computers(pair.db.path).first
      pair.app.sync_record.ended!(entry, Burl::Serve::SyncRecord::Ended::Failed, "it said no", at: now)
      pair.app.syn_row_time(url, now).should eq("paired Dec 19")
      pair.app.sync_record.signed!(pair.db.path, pair.root.fingerprint, "Studio Mac", url,
        pair.host.host_key.pair.fingerprint, Time.utc(2026, 12, 21, 12, 0))
      pair.app.syn_row_time(url, now).should eq("synced Dec 21")
      pair.app.sync_record.ended!(entry, Burl::Serve::SyncRecord::Ended::Failed, "it said no", at: now)
      pair.app.syn_row_time(url, now).should eq("synced Dec 21")
    end
  end

  it "is left out where the record has none, and for a sync made with another key" do
    syn_pair do |pair|
      url = pair.host.base_url
      now = Time.utc(2026, 12, 23, 18, 0)
      pair.app.sync_record.signed!(pair.db.path, pair.root.fingerprint, "Studio Mac", url,
        Burl::Serve::HostKeyPair.generate.fingerprint, Time.utc(2026, 12, 21, 12, 0))
      pair.app.syn_row_time(url, now).should be_nil
    end
  end
end

describe "Burl::UI::App.disc_dated" do
  now = Time.utc(2026, 12, 23, 18, 0)
  utc = Time::Location::UTC

  it "says today with the time, and otherwise the month and day" do
    Burl::UI::App.disc_dated("synced", Time.utc(2026, 12, 23, 14, 32), now, utc).should eq("synced today 14:32")
    Burl::UI::App.disc_dated("paired", Time.utc(2026, 12, 19, 9, 0), now, utc).should eq("paired Dec 19")
    Burl::UI::App.disc_dated("synced", Time.utc(2025, 12, 19, 9, 0), now, utc).should eq("synced Dec 19 2025")
  end
end
