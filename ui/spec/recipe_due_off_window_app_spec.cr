require "./spec_helper"
require "./support/app_helpers"
require "./support/due_frames"

# A run that falls due works its lists off the window, as a run by hand does
# (note 2897 unit 10): nobody clicked it, so a freeze would take a person
# unawares. Every `dueoff_` helper is this file's own.
class Burl::UI::App
  @dueoff_now : Time? = nil

  def schedule_now : Time
    @dueoff_now || previous_def
  end

  def dueoff_setup!(now : Time) : Nil
    @window_w = 1280
    @window_h = 800
    @dueoff_now = now
    self.lists_shown_first = true
    apply_pane_row!(@splitter.position)
  end

  # The due-check's part of a frame.
  def dueoff_frame! : Nil
    @elapsed += 1.0
    @frame += 1
    drain_queue!
    due_frames!
  end

  # One item of the lists being worked out.
  def dueoff_item! : Nil
    recipe_turn!(Time::Span.zero)
  end

  # Frames and turns until nothing is left to work out or to run.
  def dueoff_finish! : Nil
    1000.times do
      recipe_frame_drawn!
      recipe_frame_shown!(false)
      recipe_start_shown_list!
      recipe_turn!(1.second) unless @recipe_kept.working.empty?
      dueoff_frame!
    end
  end

  def dueoff_working? : Bool
    !@recipe_kept.working.empty?
  end

  def dueoff_footer : String
    footer_file_details
  end

  # A quit or another notebook asks to go: true while it is held. `went`
  # says it was let go on.
  getter? dueoff_went = false

  def dueoff_ask!(verb : String) : Bool
    ask_before_leaving?(verb, "quit") { @dueoff_went = true }
  end

  # A frame drawn and shown, and the one after it.
  def dueoff_shown! : Nil
    recipe_frame_drawn!
    recipe_frame_shown!(false)
    recipe_start_shown_list!
  end

  # File > Open, on a notebook at `path`.
  def dueoff_open!(path : String) : Nil
    open_database!(path)
  end

  def dueoff_leave! : Nil
    recipe_abandon_work!
  end

  # The stop button, on the recipe whose list is being worked out.
  def dueoff_stop!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
    recipe_stop!
  end

  # The RUN bar of the recipe `id`, as it would be drawn.
  def dueoff_bar(id : Int64) : {String, Array({String, String}), String}
    @tree.select_item(id)
    reload_body_from_tree!
    recipe_run_bar_parts
  end

  # As a new minute would: what is due is looked at again.
  def dueoff_again! : Nil
    @schedule_checked = nil
  end

  def dueoff_run!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
    recipe_run!
    recipe_frame_drawn!
    recipe_frame_shown!(false)
    recipe_start_shown_list!
  end
end

private DUEOFF_NOW   = Time.utc(2099, 1, 5, 7, 1)
private DUEOFF_LIST  = "  Tasks of [[Inbox]] with project \"home\" as home\n  Move home to [[Today]]"
private DUEOFF_WRITE = "  Make markdown note \"First\" under [[Lists]]"

private record DueOff, app : Burl::UI::App, db : Burl::Database, notes : Burl::Notes, stable : String,
  today : Int64, inbox : Int64, hand : Int64, due : Int64 do
  def moved : Int32
    notes.find(today).not_nil!.body.lines.size - 1
  end

  def reasons : Array(String)
    Burl::Recipe::Schedule::TableRunLog.new(db.db).list(stable).compact_map { |row| JSON.parse(row.detail)["reason"]?.try(&.as_s?) }
  end

  def records : Array(String)
    Burl::Recipe::Schedule::TableRunLog.new(db.db).list(stable).map(&.outcome)
  end
end

# `first` is a step before the list, which writes.
private def dueoff_window(first : String? = nil, tasks : Int32 = 3, &)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    db = Burl::Database.create(File.join(dir, "n.burl"))
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Lists")
    body = tasks == 3 ? "One +home\nTwo +home\nThree +home" : (1..tasks).join('\n') { |i| "Task #{i} +home" }
    inbox = notes.create(nil, "Inbox", body, format: "todotxt").id
    today = notes.create(nil, "Today", "Walk +health", format: "todotxt").id
    steps = first ? "#{first}\n#{DUEOFF_LIST}" : DUEOFF_LIST
    due = notes.create(nil, "Tidy", "Recipe: Tidy\n  Schedule: every day at 07:00\n" + steps, format: "recipe")
    hand = notes.create(nil, "Hand", "Recipe: Hand\n" + DUEOFF_LIST, format: "recipe").id
    Burl::Recipe::Acceptance.new(db.db, notes).accept!(due.id)
    Burl::Recipe::Acceptance.new(db.db, notes).accept!(hand)
    db.save
    app = Burl::UI::App.new(notes, db)
    begin
      app.dueoff_setup!(DUEOFF_NOW)
      yield DueOff.new(app, db, notes, due.stable_id, today, inbox, hand, due.id)
    ensure
      app.dueoff_leave!
      app.close_database!
    end
  ensure
    previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
    previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
  end
end

describe "a run that falls due over a list" do
  # Predicted: the frame that finds it due writes nothing and starts the
  # list; the footer counts it; then it lands and is recorded as ran.
  it "keeps frames drawn while it works, and records the run" do
    dueoff_window do |win|
      win.app.dueoff_frame!
      win.app.dueoff_working?.should be_true
      win.moved.should eq(0)
      win.app.dueoff_footer.should eq("Running Tidy, 0 of 3")
      win.app.dueoff_item!
      win.moved.should eq(0)
      win.app.dueoff_finish!
      win.moved.should eq(3)
      win.records.should eq(["ran"])
    end
  end

  # Predicted: a line typed meanwhile waits, and is in Inbox afterwards.
  it "keeps what a person types meanwhile" do
    dueoff_window do |win|
      win.app.dueoff_frame!
      begin
        win.notes.append_body(win.inbox, "Thursday")
        raise "the edit did not wait"
      rescue ex : Burl::Queued
        win.app.note_queued!(ex)
      end
      win.app.dueoff_finish!
      win.moved.should eq(3)
      win.notes.find(win.inbox).not_nil!.body.should contain("Thursday")
    end
  end

  # Predicted: nothing is claimed while the run by hand works, and the due
  # one runs after it: neither refused nor dropped.
  it "waits for a run by hand that is working" do
    dueoff_window do |win|
      win.app.dueoff_run!(win.hand)
      win.app.dueoff_working?.should be_true
      win.app.dueoff_frame!
      win.records.should be_empty
      win.app.dueoff_finish!
      win.records.should eq(["ran"])
      win.moved.should eq(3)
    end
  end

  # Predicted: leaving before anything was written gives the claim back, so
  # it runs at the next chance.
  it "is due again when the window left before it wrote" do
    dueoff_window do |win|
      win.app.dueoff_frame!
      win.app.dueoff_leave!
      win.records.should be_empty
      win.moved.should eq(0)
      win.app.dueoff_again!
      win.app.dueoff_finish!
      win.records.should eq(["ran"])
      win.moved.should eq(3)
    end
  end

  # Predicted: stop before anything was written is final for this time.
  it "is skipped when a person stops it before it wrote" do
    dueoff_window do |win|
      win.app.dueoff_frame!
      win.app.dueoff_stop!(win.due)
      win.app.dueoff_finish!
      win.records.should eq(["skipped"])
      win.reasons.should eq(["stopped before it wrote anything"])
      win.moved.should eq(0)
    end
  end

  # Predicted: what has written is finished before the window goes.
  it "is finished when the window leaves after it wrote" do
    dueoff_window(first: DUEOFF_WRITE) do |win|
      win.app.dueoff_frame!
      win.app.dueoff_working?.should be_true
      win.app.dueoff_leave!
      win.records.should eq(["ran"])
      win.moved.should eq(3)
    end
  end

  # Predicted: stopped after it wrote, it failed part way, keeping the note.
  it "failed part way when a person stops it after it wrote" do
    dueoff_window(first: DUEOFF_WRITE) do |win|
      win.app.dueoff_frame!
      win.app.dueoff_stop!(win.due)
      win.app.dueoff_finish!
      win.records.should eq(["failed"])
      win.reasons.should eq(["stopped part way"])
      win.moved.should eq(0)
    end
  end

  # Predicted: with 2000 items left after a write, the leave is held for one
  # drawn frame that says so, and nothing is done until it has been shown.
  {"Quit" => "Finishing \"Tidy\", then burl closes", "Open" => "Finishing \"Tidy\", then the notebook opens"}.each do |verb, line|
    it "says what it finishes before #{verb.downcase} does it" do
      dueoff_window(first: DUEOFF_WRITE, tasks: 2000) do |win|
        win.app.dueoff_frame!
        win.app.dueoff_ask!(verb).should be_true
        win.app.dueoff_footer.should eq(line)
        # The claim is in the log already; nothing is moved yet.
        win.moved.should eq(0)
        win.app.dueoff_went?.should be_false
        win.app.dueoff_shown!
        win.app.dueoff_went?.should be_true
        # A quit goes. Another notebook can be refused, and the run is still
        # going, so the next ask says it again.
        win.app.dueoff_ask!(verb).should eq(verb == "Open")
      end
    end
  end

  # Predicted: a short finish is not announced.
  it "says nothing before a short finish" do
    dueoff_window(first: DUEOFF_WRITE) do |win|
      win.app.dueoff_frame!
      win.app.dueoff_ask!("Quit").should be_false
    end
  end

  # Predicted: stop ends a run that is being finished as it ends a stopped
  # list, and the leave then goes at the next frame, the rest not moved.
  it "is stopped while burl finishes it, and burl then closes" do
    dueoff_window(first: DUEOFF_WRITE, tasks: 2000) do |win|
      win.app.dueoff_frame!
      win.app.dueoff_ask!("Quit").should be_true
      win.app.dueoff_bar(win.due)[1].should eq([{"stop", "recipe-stop"}])
      win.app.dueoff_stop!(win.due)
      win.app.dueoff_bar(win.due)[2].should start_with("stopped by you")
      win.app.dueoff_shown!
      win.app.dueoff_went?.should be_true
      win.moved.should eq(0)
      win.records.should eq(["failed"])
    end
  end
end

# How many of this process's handles are on the notebook at `path` or on the
# files beside it.
private def dueoff_held(path : String) : Int32
  Dir.glob("/proc/self/fd/*").count { |fd| File.readlink?(fd).try(&.starts_with?(path)) || false }
end

private def dueoff_records(path : String, stable : String) : Array(String)
  reader = Burl::Database.open_reader(path, read_only: true)
  begin
    Burl::Recipe::Schedule::TableRunLog.new(reader.db).list(stable).map(&.outcome)
  ensure
    reader.close
  end
end

# The notebook is closed at a switch. A working run asked anything of it
# after that gets a connection the pool makes anew, which nothing closes.
describe "another notebook opened while a scheduled recipe works" do
  {"before it wrote" => {nil, [] of String}, "after it wrote" => {DUEOFF_WRITE, ["ran"]}}.each do |said, (first, outcomes)|
    it "leaves no handle on the notebook it left, #{said}" do
      dueoff_window(first: first) do |win|
        win.app.dueoff_frame!
        win.app.dueoff_working?.should be_true
        left = win.db.path
        other = File.join(File.dirname(left), "other.burl")
        Burl::Database.create(other).close
        win.app.dueoff_open!(other)
        win.app.dueoff_working?.should be_false
        dueoff_held(left).should eq(0)
        dueoff_records(left, win.stable).should eq(outcomes)
      end
    end
  end

  # The open fails before anything of the run is ended.
  it "goes on with the run when the other notebook cannot be opened" do
    dueoff_window do |win|
      win.app.dueoff_frame!
      junk = File.join(File.dirname(win.db.path), "junk.burl")
      File.write(junk, "not a notebook " * 100)
      expect_raises(Exception) { win.app.dueoff_open!(junk) }
      win.app.dueoff_working?.should be_true
      win.app.dueoff_finish!
      win.records.should eq(["ran"])
      win.moved.should eq(3)
    end
  end

  # Predicted: the bar of a due run's recipe offers stop, as a run by hand's
  # does, and after it says who stopped it; before and after any write.
  {nil => "before it wrote", DUEOFF_WRITE => "after it wrote"}.each do |first, when_|
    it "is stopped from its recipe's bar #{when_}" do
      dueoff_window(first: first) do |win|
        win.app.dueoff_frame!
        left, buttons, right = win.app.dueoff_bar(win.due)
        {left, buttons}.should eq({"run", [{"stop", "recipe-stop"}]})
        right.should start_with("running  .  ")
        win.app.dueoff_stop!(win.due)
        _, buttons, right = win.app.dueoff_bar(win.due)
        right.should start_with("stopped by you")
        buttons.should eq([{"close", "recipe-close"}])
        win.moved.should eq(0)
      end
    end
  end

  # Predicted: stopped or not, a due run is not recorded as one by hand.
  it "records a stopped due run once" do
    dueoff_window(first: DUEOFF_WRITE) do |win|
      win.app.dueoff_frame!
      win.app.dueoff_stop!(win.due)
      win.app.dueoff_bar(win.due)
      win.app.dueoff_finish!
      win.records.should eq(["failed"])
    end
  end
end
