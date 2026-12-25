require "./spec_helper"
require "./support/app_helpers"
require "./support/due_frames"

# A run that falls due over a recipe that finds across the notebook makes its
# one write across frames (note 3044): the window goes on drawing, reads the
# notebook as it was, and nothing else writes until the run has ended. Every
# `duewhole_` helper is this file's own.
class Burl::UI::App
  @duewhole_now : Time? = nil

  def schedule_now : Time
    @duewhole_now || previous_def
  end

  def duewhole_setup!(now : Time) : Nil
    @window_w = 1280
    @window_h = 800
    @duewhole_now = now
    self.lists_shown_first = true
    apply_pane_row!(@splitter.position)
  end

  # The due-check's part of a frame.
  def duewhole_frame! : Nil
    @elapsed += 1.0
    @frame += 1
    drain_queue!
    due_frames!
  end

  # The run goes as far as one step, or one item of a list.
  def duewhole_item! : Nil
    recipe_turn!(Time::Span.zero)
  end

  # Frames and turns until nothing is left to run.
  def duewhole_finish! : Nil
    200.times do
      recipe_turn!(1.second) unless @recipe_kept.working.empty?
      duewhole_frame!
    end
  end

  def duewhole_working? : Bool
    !@recipe_kept.working.empty?
  end

  def duewhole_leave! : Nil
    recipe_abandon_work!
  end

  def duewhole_stop!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
    recipe_stop!
  end

  def duewhole_save! : Nil
    save_now!
  end

  def duewhole_again! : Nil
    @schedule_checked = nil
  end

  def duewhole_open!(path : String) : Nil
    open_database!(path)
  end
end

private DUEWHOLE_NOW = Time.utc(2099, 1, 5, 7, 1)

private record DueWhole, app : Burl::UI::App, db : Burl::Database, notes : Burl::Notes, stable : String,
  due : Int64, shelf : Int64, inbox : Int64, pages : Array(Int64) do
  def ranked : Int32
    pages.count { |id| notes.find(id).not_nil!.body.starts_with?("(A) ") }
  end

  def shelved : String
    notes.find(shelf).not_nil!.body
  end

  def rows
    Burl::Recipe::Schedule::TableRunLog.new(db.db).list(stable)
  end

  def records : Array(String)
    rows.map(&.outcome)
  end

  def reasons : Array(String)
    rows.compact_map { |row| JSON.parse(row.detail)["reason"]?.try(&.as_s?) }
  end
end

# `linking` notes in Box hold one task that links the Roadmap. The recipe
# writes to Shelf first, then ranks each of those tasks.
private def duewhole_window(linking : Int32 = 3, &)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    db = Burl::Database.create(File.join(dir, "n.burl"))
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Roadmap", body: "the plan")
    shelf = notes.create(nil, "Shelf").id
    inbox = notes.create(nil, "Inbox", "One", format: "todotxt").id
    box = notes.create(nil, "Box")
    pages = (1..linking).map { |i| notes.create(box.id, "Page #{i}", body: "see [[Roadmap]]", format: "todotxt").id }
    due = notes.create(nil, "Rank", "Recipe: Rank\n  Schedule: every day at 07:00\n" \
                                    "  Add text \"seen\" to [[Shelf]]\n" \
                                    "  Find note linking to [[Roadmap]] as pages\n" \
                                    "  Find task in pages as calls\n" \
                                    "  Set priority of calls to \"A\"", format: "recipe")
    Burl::Recipe::Acceptance.new(db.db, notes).accept!(due.id)
    db.save
    app = Burl::UI::App.new(notes, db)
    begin
      app.duewhole_setup!(DUEWHOLE_NOW)
      yield DueWhole.new(app, db, notes, due.stable_id, due.id, shelf, inbox, pages)
    ensure
      app.duewhole_leave!
      app.close_database!
    end
  ensure
    previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
    previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
  end
end

# The first step has run and nothing is committed.
private def duewhole_part_way(win : DueWhole) : Nil
  win.app.duewhole_frame!
  3.times { win.app.duewhole_item! }
  win.app.duewhole_working?.should be_true
end

# Another machine's note, sent to a host in this process while the run is part
# way. The block sends; it is not answered until the run has ended.
private def duewhole_sent(win : DueWhole, stop : Bool = false, end_access : Bool = false, &send : String, String, Burl::Database ->) : Nil
  path = File.join(File.dirname(win.db.path), "sent.burl")
  win.db.save_copy_to(path)
  sender = Burl::Database.open(path)
  Burl::Notes.new(sender.db).create(nil, "From the phone")
  sender.save
  gate = Burl::Serve::Gate.new
  host = Burl::Serve::Host.new(win.db, gate, File.dirname(path), log: nil, receive_enabled: true)
  host.bind("127.0.0.1", 0)
  spawn { host.listen }
  answered = Channel(Exception?).new(1)
  begin
    duewhole_part_way(win)
    spawn do
      send.call(host.base_url, gate.code, sender)
      answered.send(nil)
    rescue ex
      answered.send(ex)
    end
    sleep 500.milliseconds
    win.app.duewhole_working?.should be_true
    early = select
    when told = answered.receive
      told.try(&.message) || "answered"
    else
      nil
    end
    early.should be_nil
    host.close if stop
    host.end_code_access! if end_access
    win.app.duewhole_finish!
    select
    when told = answered.receive
      told.try { |ex| raise ex } unless stop || end_access
    when timeout(15.seconds)
      fail "the send was not answered"
    end
    sleep 500.milliseconds
    win.records.should eq(["ran"])
    win.notes.all.map(&.title).includes?("From the phone").should eq(!stop && !end_access)
  ensure
    host.close unless stop
    sender.close
  end
end

describe "a scheduled run across the notebook, on the window" do
  it "writes nothing anyone reads until it ends, then all of it" do
    duewhole_window do |win|
      duewhole_part_way(win)
      win.shelved.should eq("")
      win.ranked.should eq(0)
      win.app.duewhole_finish!
      win.shelved.should contain("seen")
      win.ranked.should eq(3)
      win.records.should eq(["ran"])
    end
  end

  # A wait would hold the one thread the run needs to end.
  it "refuses a write it cannot queue, at once" do
    duewhole_window do |win|
      duewhole_part_way(win)
      expect_raises(Burl::QueueAhead) { Burl::WriteTransaction.open(win.db.db) { } }
      win.app.duewhole_finish!
      win.records.should eq(["ran"])
    end
  end

  it "keeps what a person types meanwhile" do
    duewhole_window do |win|
      duewhole_part_way(win)
      begin
        win.notes.append_body(win.inbox, "Thursday")
        raise "the edit did not wait"
      rescue ex : Burl::Queued
        win.app.note_queued!(ex)
      end
      win.app.duewhole_finish!
      win.ranked.should eq(3)
      win.notes.find(win.inbox).not_nil!.body.should contain("Thursday")
    end
  end

  # A checkpoint under the run's write fails, and would wait to.
  it "saves nothing under the run's write, and goes on" do
    duewhole_window do |win|
      duewhole_part_way(win)
      win.app.duewhole_save!
      win.app.duewhole_working?.should be_true
      win.app.duewhole_finish!
      win.records.should eq(["ran"])
    end
  end

  # Another machine's send is applied on this thread: a wait would hold the
  # run and the send both.
  it "refuses a send that arrives part way, and takes it afterwards" do
    duewhole_window do |win|
      sent = File.join(File.dirname(win.db.path), "sent.burl")
      win.db.save_copy_to(sent)
      other = Burl::Database.open(sent)
      Burl::Notes.new(other.db).create(nil, "From the phone")
      other.save
      other.close
      duewhole_part_way(win)
      from = Time.instant
      expect_raises(Burl::QueueAhead) { win.db.import_from!(sent, from_network: true) }
      (Time.instant - from).should be < 1.second
      win.app.duewhole_finish!
      win.records.should eq(["ran"])
      win.db.import_from!(sent, from_network: true)
      win.notes.all.map(&.title).should contain("From the phone")
    end
  end

  # The road a phone sends by.
  it "refuses a sync's objects that arrive part way" do
    duewhole_window do |win|
      sent = File.join(File.dirname(win.db.path), "sent.burl")
      win.db.save_copy_to(sent)
      other = Burl::Database.open(sent)
      Burl::Notes.new(other.db).create(nil, "From the phone")
      other.save
      up = Burl::SyncExchange.up(other, [] of String, true)
      other.close
      duewhole_part_way(win)
      expect_raises(Burl::QueueAhead) { Burl::SyncExchange.ingest_up!(win.db, up) }
      win.app.duewhole_finish!
      win.records.should eq(["ran"])
    end
  end

  # No sender tries a refused send again by itself, so the host holds it.
  it "keeps a file sent to it part way, and takes it once the run has ended" do
    duewhole_window do |win|
      duewhole_sent(win) { |url, code, sender| Burl::Serve::Client.send(url, code, sender.path).nothing_to_do.should be_false }
    end
  end

  it "keeps the objects a sync sends part way, and takes them once the run has ended" do
    duewhole_window do |win|
      held = Burl::Merkle.new(win.db.db).roots.map(&.hash).uniq!
      duewhole_sent(win) { |url, code, sender| Burl::Serve::Client.send_up(url, code, sender, held).not_nil!.nothing_to_do.should be_false }
    end
  end

  it "takes no file that waited once the host has stopped" do
    duewhole_window do |win|
      duewhole_sent(win, stop: true) { |url, code, sender| Burl::Serve::Client.send(url, code, sender.path) }
    end
  end

  it "takes no sync's objects that waited once the host has stopped" do
    duewhole_window do |win|
      held = Burl::Merkle.new(win.db.db).roots.map(&.hash).uniq!
      duewhole_sent(win, stop: true) { |url, code, sender| Burl::Serve::Client.send_up(url, code, sender, held) }
    end
  end

  it "takes no file that waited once access by code was ended" do
    duewhole_window do |win|
      duewhole_sent(win, end_access: true) { |url, code, sender| Burl::Serve::Client.send(url, code, sender.path) }
    end
  end

  it "takes no sync's objects that waited once access by code was ended" do
    duewhole_window do |win|
      held = Burl::Merkle.new(win.db.db).roots.map(&.hash).uniq!
      duewhole_sent(win, end_access: true) { |url, code, sender| Burl::Serve::Client.send_up(url, code, sender, held) }
    end
  end

  # A covered or dark window can be given a frame only now and then, and the
  # run holds the write until it ends.
  it "does all it has left in the first turn that comes late" do
    duewhole_window do |win|
      duewhole_part_way(win)
      sleep 600.milliseconds
      win.app.duewhole_item!
      win.app.duewhole_working?.should be_false
    end
  end

  it "takes the run back in a late turn once it has held the write too long" do
    was = Burl::Recipe::Schedule::Started.held_most
    Burl::Recipe::Schedule::Started.held_most = 500.milliseconds
    duewhole_window do |win|
      duewhole_part_way(win)
      sleep 600.milliseconds
      win.app.duewhole_item!
      win.app.duewhole_working?.should be_false
      win.app.duewhole_finish!
      win.records.should eq(["failed"])
    end
  ensure
    Burl::Recipe::Schedule::Started.held_most = was.not_nil!
  end

  it "draws nothing while it holds the write and burl is not in front" do
    duewhole_window do |win|
      duewhole_part_way(win)
      win.app.whole_run_unwatched?(false).should be_true
      win.app.whole_run_unwatched?(true).should be_false
      win.app.duewhole_finish!
      win.app.whole_run_unwatched?(false).should be_false
    end
  end

  it "draws again after a run that was taken back" do
    duewhole_window(101) do |win|
      duewhole_part_way(win)
      win.app.whole_run_unwatched?(false).should be_true
      win.app.duewhole_finish!
      win.records.should eq(["failed"])
      win.app.whole_run_unwatched?(false).should be_false
    end
  end

  it "takes everything back when a person stops it" do
    duewhole_window do |win|
      duewhole_part_way(win)
      win.app.duewhole_stop!(win.due)
      win.app.duewhole_finish!
      win.records.should eq(["skipped"])
      win.reasons.should eq(["stopped before it wrote anything"])
      win.shelved.should eq("")
      win.ranked.should eq(0)
    end
  end

  it "is due again when the window leaves part way" do
    duewhole_window do |win|
      duewhole_part_way(win)
      win.app.duewhole_leave!
      win.records.should be_empty
      win.shelved.should eq("")
      win.app.duewhole_again!
      win.app.duewhole_finish!
      win.records.should eq(["ran"])
      win.ranked.should eq(3)
    end
  end

  it "gives the claim back when the window leaves with an edit waiting" do
    duewhole_window do |win|
      duewhole_part_way(win)
      begin
        win.notes.append_body(win.inbox, "Thursday")
      rescue ex : Burl::Queued
        win.app.note_queued!(ex)
      end
      win.app.duewhole_leave!
      win.records.should be_empty
      win.notes.find(win.inbox).not_nil!.body.should contain("Thursday")
    end
  end

  it "leaves the notebook as it was when another one is opened" do
    duewhole_window do |win|
      duewhole_part_way(win)
      left = win.db.path
      other = File.join(File.dirname(left), "other.burl")
      Burl::Database.create(other).close
      win.app.duewhole_open!(other)
      win.app.duewhole_working?.should be_false
      reader = Burl::Database.open_reader(left, read_only: true)
      begin
        Burl::Notes.new(reader.db).find(win.shelf).not_nil!.body.should eq("")
        Burl::Recipe::Schedule::TableRunLog.new(reader.db).list(win.stable).should be_empty
      ensure
        reader.close
      end
    end
  end

  it "writes nothing over the limit, and says so" do
    duewhole_window(101) do |win|
      win.app.duewhole_frame!
      win.app.duewhole_finish!
      win.records.should eq(["failed"])
      win.reasons.first.should start_with("it would change more than 100 notes")
      win.shelved.should eq("")
      win.ranked.should eq(0)
    end
  end

  it "writes nothing when it kept the notebook too long" do
    duewhole_window do |win|
      most = Burl::Recipe::Schedule::Started.held_most
      begin
        Burl::Recipe::Schedule::Started.held_most = Time::Span.zero
        win.app.duewhole_frame!
        win.app.duewhole_finish!
      ensure
        Burl::Recipe::Schedule::Started.held_most = most
      end
      win.records.should eq(["failed"])
      win.reasons.first.should start_with("it kept the notebook busy")
      win.shelved.should eq("")
    end
  end

  # Another process took the lock after the claim: no wait on the window.
  it "waits for another process's write and runs after it" do
    duewhole_window do |win|
      win.app.duewhole_frame!
      DB.open("sqlite3://#{win.db.path}") do |other|
        other.using_connection do |conn|
          conn.exec "BEGIN IMMEDIATE"
          started = Time.instant
          win.app.duewhole_item!
          (Time.instant - started).should be < 2.seconds
          win.shelved.should eq("")
          conn.exec "ROLLBACK"
        end
      end
      win.app.duewhole_finish!
      win.records.should eq(["ran"])
      win.ranked.should eq(3)
    end
  end
end
