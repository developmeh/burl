require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"
require "./support/write_causes"
require "./support/key_input_stub"

# Plan 280, MR-PANE (note 1068): the proposal pane, driven as a person
# drives it, to the frames of REVIEW 1045 and REVIEW 2332. Helpers are
# prefixed `pap_`, since every ui spec shares one binary.
class Burl::UI::App
  def pap_mode : Mode
    @mode
  end

  def pap_step(step : String) : Nil
    run_script_step(step)
  end

  def pap_menu : Array(String)
    refresh_queued_conflicts
    file_menu_entries.map(&.label)
  end

  def pap_press(key : Keys::Key) : Nil
    @key_input = KmStubInput.new([key], Keys::Mods::None)
    update_proposals
  end
end

private def pap_set(db : Burl::Database, title : String, index : Int32, text : String) : Nil
  note = Burl::Notes.new(db.db).all.find! { |n| n.title == title }
  blocks = Burl::Blocks.new(db.db)
  blocks.set_text(blocks.of(note.id)[index].stable_id, text)
end

private def pap_lines(db : Burl::Database, title : String) : Array(String)
  note = Burl::Notes.new(db.db).all.find! { |n| n.title == title }
  Burl::Blocks.new(db.db).of(note.id).map(&.text)
end

private def pap_on_copy(path : String, &)
  copy = Burl::Database.open(path)
  begin
    yield copy
    copy.save
  ensure
    copy.close
  end
end

# Home with Alpha and Beta, a published copy that edits Alpha's two lines
# (contested: home edited them too) and Beta's (clean), applied through
# the preview as a person applies it.
private def pap_arrived(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo")
      notes.create(nil, "Beta", body: "untouched")
      home.save
      copy_path = File.join(dir, "copy.burl")
      home.publish_copy_to(copy_path)
      pap_on_copy(copy_path) do |copy|
        pap_set(copy, "Alpha", 0, "one, the copy's")
        pap_set(copy, "Alpha", 1, "two, the copy's")
        pap_set(copy, "Beta", 0, "clean, the copy's")
      end
      pap_set(home, "Alpha", 0, "one, home's")
      pap_set(home, "Alpha", 1, "two, home's")
      home.save
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.preview_copy!(copy_path)
      app.apply_merge_preview!
      yield app, home, copy_path
    end
  ensure
    previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
  end
end

describe "The proposal pane (MR-PANE, note 1068)" do
  it "opens no dialog on arrival, and the footer says what applied and what waits" do
    pap_arrived do |app, _home, _copy_path|
      app.pap_mode.should eq(Burl::UI::App::Mode::Tree)
      app.footer_file_details.should end_with(": 1 change applied, 2 wait for you  [ Proposals ]")
    end
  end

  it "opens on the open proposal, with its two items waiting" do
    pap_arrived do |app, _home, _copy_path|
      app.pap_step("open-proposals")
      app.pap_mode.should eq(Burl::UI::App::Mode::Proposals)
      app.selected_proposal.not_nil!.state.should eq("open")
      app.proposal_waiting.map(&.theirs_text).sort.should eq(["one, the copy's", "two, the copy's"])
    end
  end

  it "takes Theirs on one item, lists it as decided, and undoes it" do
    pap_arrived do |app, home, _copy_path|
      app.pap_step("open-proposals")
      row = app.proposal_waiting.find! { |r| r.theirs_text == "one, the copy's" }
      app.proposal_answer!(row.id, Burl::Conflicts::Resolution::Theirs)
      pap_lines(home, "Alpha").should eq(["one, the copy's", "two, home's"])
      app.proposal_waiting.size.should eq(1)
      app.proposal_decided.map(&.resolution).should eq(["theirs"])
      app.proposal_undo!(app.proposal_decided.first.id)
      pap_lines(home, "Alpha").should eq(["one, home's", "two, home's"])
      app.proposal_waiting.size.should eq(2)
      app.proposal_notice.should be_nil
    end
  end

  it "says why an undo is not allowed, and changes nothing" do
    pap_arrived do |app, home, _copy_path|
      app.pap_step("open-proposals")
      row = app.proposal_waiting.find! { |r| r.theirs_text == "one, the copy's" }
      app.proposal_answer!(row.id, Burl::Conflicts::Resolution::Theirs)
      pap_set(home, "Alpha", 0, "one, changed since")
      app.proposal_undo!(app.proposal_decided.first.id)
      app.proposal_notice.should eq("Alpha changed after your answer. Undo is not allowed.")
      pap_lines(home, "Alpha")[0].should eq("one, changed since")
    end
  end

  it "answers the rest at once, closes the proposal, and the footer stops saying so" do
    pap_arrived do |app, home, _copy_path|
      app.pap_step("open-proposals")
      app.pap_step("proposal-rest-mine")
      pap_lines(home, "Alpha").should eq(["one, home's", "two, home's"])
      app.selected_proposal.not_nil!.state.should eq("accepted")
      app.proposal_footer_text.should be_nil
      app.footer_file_details.should_not contain(Burl::UI::Footer::PROPOSALS_LINK)
    end
  end

  it "says why Undo them cannot, and changes nothing" do
    pap_arrived do |app, home, _copy_path|
      app.pap_step("open-proposals")
      before = pap_lines(home, "Beta")
      app.pap_step("proposal-undo-arrival")
      app.proposal_notice.should eq(Burl::Proposals::ARRIVAL_OFF)
      pap_lines(home, "Beta").should eq(before)
      app.selected_proposal.should_not be_nil
    end
  end

  it "closes with Escape, and Edit... comes back to the pane" do
    pap_arrived do |app, _home, _copy_path|
      app.pap_step("open-proposals")
      app.proposal_edit!(app.proposal_waiting.first.id)
      app.pap_mode.should eq(Burl::UI::App::Mode::MergeEditor)
      app.merge_editor_cancel!
      app.pap_mode.should eq(Burl::UI::App::Mode::Proposals)
      app.pap_press(Burl::UI::Keys::Key.parse("Escape"))
      app.pap_mode.should eq(Burl::UI::App::Mode::Tree)
    end
  end

  it "lists the copy's earlier arrival under its newer one, read-only, and moves with Up and Down" do
    pap_arrived do |app, home, copy_path|
      pap_on_copy(copy_path) { |copy| pap_set(copy, "Alpha", 1, "two, again") }
      home.import_from!(copy_path)
      app.pap_step("open-proposals")
      app.selected_proposal.not_nil!.state.should eq("open")
      app.pap_press(Burl::UI::Keys::Key.parse("Down"))
      closed = app.selected_proposal.not_nil!
      {closed.state, closed.under.nil?}.should eq({"superseded", false})
      app.proposal_waiting.map(&.theirs_text).sort.should eq(["one, the copy's", "two, the copy's"])
      app.proposal_header_sub(closed).should contain("read-only")
      app.pap_press(Burl::UI::Keys::Key.parse("Up"))
      app.selected_proposal.not_nil!.state.should eq("open")
    end
  end

  it "shows what the arrival applied, and says so once it is no longer kept" do
    pap_arrived do |app, home, _copy_path|
      app.pap_step("open-proposals")
      app.pap_step("proposal-show-applied")
      app.proposal_applied.not_nil!.map { |a| {a.kind, a.title} }.should eq([{"modified", "Beta"}])
      app.pap_step("proposal-show-applied")
      home.compact!(history_keep: 0, history_max_age_days: 0, checkpoint_dense_hours: 0,
        checkpoint_daily_keep_days: 0, checkpoint_monthly_keep_days: 0, consumed_keep_days: 0)
      app.pap_step("proposal-show-applied")
      app.proposal_applied.should be_nil
      app.proposal_counts(app.selected_proposal.not_nil!).should eq("0 note change(s), 1 block change(s)")
    end
  end
end

describe "F10 while a proposal is open (MR-PANE, burl-coordinator 2026-12-07)" do
  # Never both rows: as one more row "Proposals" made the menu too tall for
  # an 800x450 window, so it takes "Resolve conflicts (n)"'s place.
  it "shows Proposals, not Resolve conflicts, and the resolver row only for a row no open proposal holds" do
    pap_arrived do |app, home, _copy_path|
      labels = app.pap_menu
      labels.should contain("Proposals")
      labels.any?(&.starts_with?("Resolve conflicts")).should be_false
      home.db.exec "UPDATE imports SET state = 'accepted' WHERE state = 'open'"
      labels = app.pap_menu
      labels.should contain("Resolve conflicts (2)")
      labels.should_not contain("Proposals")
    end
  end
end

describe "The order card's moved lines (MR-PANE, REVIEW 2332 item 2)" do
  it "marks both lines of a swap, and only the line taken from the end" do
    base = %w[Passport Tickets Charger Snacks Book]
    Burl::UI::OrderMoves.moved(base, %w[Tickets Passport Charger Snacks Book]).should eq(Set{0, 1})
    Burl::UI::OrderMoves.moved(base, %w[Passport Book Tickets Charger Snacks]).should eq(Set{1})
    Burl::UI::OrderMoves.moved(base, base).should be_empty
  end
end

# Plan 3242: what answering a proposal says when it is not saved.
describe "a proposal's answer that cannot be written" do
  {"a held lock", "a table from outside"}.each do |cause|
    it "says it could not resolve, after #{cause}" do
      pap_arrived do |app, home, _copy_path|
        app.pap_step("open-proposals")
        app.spec_without_queue!
        row = app.proposal_waiting.first
        answer = -> { Burl::WriteTransaction.with_busy_timeout(0) { app.proposal_answer!(row.id, Burl::Conflicts::Resolution::Theirs) } }
        if cause == "a held lock"
          wc_holding_lock(home) { answer.call }
        else
          wc_add_unknown_table(home)
          answer.call
        end
        app.spec_status.should eq("could not resolve - another program is writing")
        app.proposal_waiting.size.should eq(2)
      end
    end
  end
end
