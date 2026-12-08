require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Ticket #376 (plan 285's Backlog): a drain that declined a reorder said so
# in its preview and then nothing once applied, and a preview that the
# result contradicted put its note in `@browse_error` and closed the
# browser that shows it. Both now say so in the footer after Apply.
class Burl::UI::App
  def df_report : Burl::Import::Report?
    @merge_preview
  end
end

# Moves line `from` to stand before line `before`, keeping every line's
# id: the write `burl_task_move` ends in (`Notes#set_body_lines`), as an
# agent working beside the window would make it. No gesture in the app
# reorders lines (`Blocks#reconcile` keeps a line's ordinal), so this is
# the only way a declined reorder reaches a drain.
private def move_line(db : Burl::Database, title : String, from : Int32, before : Int32) : Nil
  notes = Burl::Notes.new(db.db)
  note = notes.all.find! { |n| n.title == title }
  lines = Burl::Blocks.new(db.db).of(note.id).map { |b| {b.stable_id.as(String?), b.text} }
  moved = lines.delete_at(from)
  lines.insert(before < from ? before : before - 1, moved)
  notes.set_body_lines(note.id, lines)
end

private def with_fork(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    with_test_db do |home|
      Burl::Notes.new(home.db).create(nil, "Errands", "(A) one\n(B) two\n(C) three", format: "todotxt")
      home.save
      copy_path = File.join(dir, "copy.burl")
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  ensure
    previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
  end
end

private def on_copy(path : String, &)
  copy = Burl::Database.open(path)
  begin
    yield copy
    copy.save
  ensure
    copy.close
  end
end

describe "App#apply_merge_preview! when the drain declined a reorder (#376)" do
  # MR-PANE (note 1068) inverted this on purpose: plain lines both sides
  # reordered now wait as one order item (I3), so the footer says what
  # waits and offers the pane, rather than saying the copy's order was
  # declined. A board's or a table's reorder is still declined.
  it "says the order waits, in the footer, with the pane's link" do
    with_fork do |home, copy_path|
      on_copy(copy_path) { |copy| move_line(copy, "Errands", 2, 0) } # C A B
      move_line(home, "Errands", 0, 2)                               # B A C
      home.save
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.preview_copy!(copy_path)
      report = app.df_report.not_nil!
      report.blocks.count(&.kind.==("declined")).should eq(0)
      report.conflict_count.should eq(1)

      app.apply_merge_preview!
      app.footer_file_details.should end_with(": 0 changes applied, 1 waits for you  [ Proposals ]")
      app.footer_file_details.should_not contain("reordered on both sides")
    end
  end

  it "says nothing of the kind for a drain that declined nothing (the absence control)" do
    with_fork do |home, copy_path|
      on_copy(copy_path) { |copy| move_line(copy, "Errands", 2, 0) }
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.preview_copy!(copy_path)
      app.df_report.not_nil!.blocks.count(&.kind.==("declined")).should eq(0)
      app.apply_merge_preview!
      app.footer_file_details.should_not contain("imported")
      app.footer_file_details.should_not contain(Burl::UI::Footer::PROPOSALS_LINK)
    end
  end
end

describe "App#apply_merge_preview! when the result contradicts the preview" do
  it "says so in the footer, not in a browser it has just closed" do
    with_fork do |home, copy_path|
      on_copy(copy_path) { |copy| move_line(copy, "Errands", 2, 0) }
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.preview_copy!(copy_path)
      app.df_report.not_nil!.nothing_to_do.should be_false
      home.import_from!(copy_path) # drained by something else meanwhile
      app.apply_merge_preview!
      app.footer_file_details.should eq("the copy was drained by something else before this applied")
    end
  end
end

# burl-ff's pass on 6c592e8a: with both, the width cut on a narrow window
# kept the declined line and dropped the divergence, the more surprising
# fact. burl-fb ruled the divergence goes first.
private def set_line(db : Burl::Database, title : String, row : Int32, text : String) : Nil
  note = Burl::Notes.new(db.db).all.find! { |n| n.title == title }
  Burl::Blocks.new(db.db).set_text(Burl::Blocks.new(db.db).of(note.id)[row].stable_id, text)
end

describe "App#apply_merge_preview! when the drain both declines a reorder and contradicts the preview" do
  # MR-PANE (note 1068): plain lines both sides reordered now wait as one
  # order item, so the declined reorder this needs is a table's, which
  # keeps plan 1009's rule. The counts are a table's; what is pinned is
  # the order of the two sentences.
  it "says the contradiction first, so a narrow footer keeps it" do
    with_fork do |home, copy_path|
      Burl::Notes.new(home.db).create(nil, "Grid", "| a |\n| b |\n| c |")
      home.save
      File.delete(copy_path)
      home.publish_copy_to(copy_path)
      on_copy(copy_path) { |copy| move_line(copy, "Grid", 2, 0) }
      move_line(home, "Grid", 0, 2)
      home.save
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.preview_copy!(copy_path)
      report = app.df_report.not_nil!
      report.blocks.count(&.kind.==("declined")).should eq(1)
      report.conflict_count.should eq(0)
      # The same line edited on both sides after the preview, so the drain
      # meets a conflict the preview did not show.
      on_copy(copy_path) { |copy| set_line(copy, "Errands", 1, "(A) one, theirs") }
      set_line(home, "Errands", 1, "(A) one, mine")

      app.apply_merge_preview!
      app.footer_file_details.should start_with("applied to ")
      app.footer_file_details.should end_with(" - imported copy.burl - 1 note(s) reordered on both sides, this file's order kept")
    end
  end
end

# #450 part b (plan 280, Paul 2026-11-19): counts that differ between the
# preview and the drain are named, the drain's and then the preview's;
# a conflict count that differs joins that one sentence, and differing
# alone keeps the sentence it always had.
class Burl::UI::App
  def df_divergence(report : Burl::Import::Report, result : Burl::Import::Result) : String?
    divergence_note(report, result)
  end
end

private def df_line(n : Int32) : Burl::Import::BlockChange
  Burl::Import::BlockChange.new("n", "T", "b#{n}", "changed", "x")
end

describe "App#apply_merge_preview! when the drain's counts differ from the preview's (#450)" do
  it "names the line count that moved, the drain's first" do
    with_fork do |home, copy_path|
      on_copy(copy_path) { |copy| set_line(copy, "Errands", 1, "(B) two, theirs") }
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.preview_copy!(copy_path)
      report = app.df_report.not_nil!
      # The fixture fired: one line, nothing else.
      {report.notes.size, report.block_change_count, report.conflict_count}.should eq({0, 1, 0})
      # A second line changed in the copy after the preview.
      on_copy(copy_path) { |copy| set_line(copy, "Errands", 2, "(C) three, theirs") }

      app.apply_merge_preview!
      app.footer_file_details.should eq("applied to 2 lines; the preview showed 1 line")
    end
  end

  it "keeps the conflict sentence when only the conflicts differ" do
    with_fork do |home, copy_path|
      on_copy(copy_path) { |copy| set_line(copy, "Errands", 1, "(B) two, theirs") }
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.preview_copy!(copy_path)
      {app.df_report.not_nil!.block_change_count, app.df_report.not_nil!.conflict_count}.should eq({1, 0})
      # Home edits the same line after the preview: the line's change
      # becomes the line's conflict, one row either way.
      set_line(home, "Errands", 1, "(B) two, mine")

      app.apply_merge_preview!
      app.footer_file_details.should eq("applied with 1 conflict(s); the preview showed 0")
    end
  end

  it "says nothing about the counts when nothing landed in between (the absence control)" do
    with_fork do |home, copy_path|
      on_copy(copy_path) { |copy| set_line(copy, "Errands", 1, "(B) two, theirs") }
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.preview_copy!(copy_path)
      app.df_report.not_nil!.block_change_count.should eq(1)
      app.apply_merge_preview!
      app.footer_file_details.should_not contain("applied")
    end
  end

  it "lists every differing count in one sentence, zeros as words" do
    with_test_db do |home|
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      note = Burl::Import::NoteChange.new("n", "T", "renamed")
      report = Burl::Import::Report.new(nil, "b", "t", false, nil,
        [note, note], [df_line(1)], 0, attachment_count: 0)
      result = Burl::Import::Result.new("i", "r", 1, note_count: 1, block_count: 2,
        attachment_count: 1)
      app.df_divergence(report, result).should eq(
        "applied to 1 note, 2 lines, 1 attachment and 1 conflict; " \
        "the preview showed 2 notes, 1 line, no attachments and no conflicts")
    end
  end
end
