require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 308 slice 3: the short-answer field's commit, on a real `App` with
# no window. burl-ff read three ways a commit could lose or misplace what
# somebody typed (2026-10-05, off source), and the coordinator ruled each:
#
# * **Break 2.** The draft was deleted before the write, so a write that
#   failed threw the text away. Now the draft goes only once the write
#   lands, and on a refusal the field stays open with the text in it.
# * **Break 3.** The commit re-found its field by ordinal in the body as
#   it is now, so a field added above it while it was open made Enter
#   fill a DIFFERENT question. Now the field is its question heading's
#   line id plus its index in that question, and a key that no longer
#   names a field is refused.
# * **Break 4.** An answer ending in `___` re-reads as an open field, so
#   it would turn the question invalid. Refused, and the text is kept.
#
# The external write is a second writer's `Notes#set_body_lines` keeping
# every line's id (the MCP's `lines` form), followed by the reload the
# frame loop runs (`#reload_from_disk!`), because a render scenario
# cannot put a step after an external write: `run_script` replays every
# step before frame 0.
#
# Fit for what the commit writes into the note and what it keeps. Not
# fit for the frame: `focus_question_field!` lays the body out with no
# font, so nothing here says where the editor draws.
class Burl::UI::App
  # A reload, then the frame the loop draws after it: a field's click
  # acts only on what a frame drew (plan 308 backlog), so each step here
  # that changes the body draws it, as the frame loop would.
  def spec_qf_reload! : Bool
    reloaded = reload_from_disk!
    spec_qf_draw!
    reloaded
  end

  def spec_qf_select!(id : Int64) : Nil
    @tree.select_item(id)
    sync_body_to_selection!
    spec_qf_draw!
  end

  # A reload with no frame after it: an outside write landing between the
  # frame that drew the fields and the click.
  def spec_qf_reload_undrawn! : Bool
    reload_from_disk!
  end

  # The reading view's pass over the body, which records the fields drawn.
  def spec_qf_draw! : Nil
    structured_body_lines unless editing_body?
  end

  def spec_qf_body : String
    body_text
  end

  def spec_qf_notice : String?
    question_notice_text
  end

  def spec_qf_open_ordinal : Int32?
    @question_field
  end

  # The buffer's lines with their ids, which is what a second writer
  # that keeps ids (the MCP's `lines` form, another burl's block sync)
  # starts from.
  def spec_qf_rows : Array({String?, String})
    (0...@body_editor.line_count).map { |i| {@body_editor.line_id(i), @body_editor.line(i)} }
  end
end

private def with_question_app(body : String, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "questions", body)
        app = Burl::UI::App.new(notes, db)
        app.spec_qf_reload!
        app.spec_qf_select!(note.id)
        app.spec_qf_body.should eq body
        yield app, notes, note.id
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# A second writer that keeps every line's id: `rows` above, with new
# lines (no id) put in front.
private def write_above(app : Burl::UI::App, notes : Burl::Notes, id : Int64, *added : String) : Nil
  notes.set_body_lines(id, added.to_a.map { |t| {nil.as(String?), t} } + app.spec_qf_rows)
  app.spec_qf_reload!
end

# The same writer, turning B's heading into a plain one and its field
# into prose: lines 5 and 7 are rewritten under their own ids.
private def write_b_away(app : Burl::UI::App, notes : Burl::Notes, id : Int64) : Nil
  rows = app.spec_qf_rows
  rows[5] = {rows[5][0], "## B"}
  rows[7] = {rows[7][0], "prose now"}
  notes.set_body_lines(id, rows)
  app.spec_qf_reload!
end

# ...and putting them back, same ids.
private def write_b_back(app : Burl::UI::App, notes : Burl::Notes, id : Int64) : Nil
  rows = app.spec_qf_rows
  rows[5] = {rows[5][0], "## B {single}"}
  rows[7] = {rows[7][0], "- [ ] ___"}
  notes.set_body_lines(id, rows)
  app.spec_qf_reload!
end

private def type_into(app : Burl::UI::App, text : String) : Nil
  text.each_char { |c| app.question_field_type_char(c) }
end

private def qf_lines(*lines : String) : String
  lines.join('\n')
end

# Two questions, each with one field: field 0 is A's Other, field 1 is
# B's bare `___`.
private TWO = qf_lines(
  "## A {single}", "", "- [ ] Yes", "- [ ] Other: ___", "",
  "## B {single}", "", "- [ ] ___")

describe "a question field's click after a write above it (plan 308 backlog)" do
  # TWO is drawn: field 1 is B's bare `___`. Another writer then puts a
  # question with a field of its own above everything, and the click on
  # field 1 comes before any frame. Place 1 now holds A's "Other: ___",
  # which was not drawn there, so no field opens and nothing is written.
  it "opens nothing when the place no longer holds the field that was drawn" do
    with_question_app(TWO) do |app, notes, id|
      before_rows = app.spec_qf_rows
      notes.set_body_lines(id, [{nil.as(String?), "## New {single}"}, {nil.as(String?), ""},
                                {nil.as(String?), "- [ ] ___"}, {nil.as(String?), ""}] + before_rows)
      app.spec_qf_reload_undrawn!
      moved = notes.find(id).not_nil!.body
      app.focus_question_field!(1)
      app.question_field_focused?.should be_false
      notes.find(id).not_nil!.body.should eq moved
    end
  end

  # The control: the same write, then the frame that draws it, then the
  # click. Place 1 is A's Other as drawn, and it opens.
  it "opens the field a frame drew after the write" do
    with_question_app(TWO) do |app, notes, id|
      before_rows = app.spec_qf_rows
      notes.set_body_lines(id, [{nil.as(String?), "## New {single}"}, {nil.as(String?), ""},
                                {nil.as(String?), "- [ ] ___"}, {nil.as(String?), ""}] + before_rows)
      app.spec_qf_reload!
      app.focus_question_field!(1)
      app.question_field_focused?.should be_true
    end
  end
end

describe "the question field's commit (plan 308 slice 3)" do
  it "positive control: writes the answer into its own field" do
    with_question_app(TWO) do |app, notes, id|
      app.focus_question_field!(1)
      type_into(app, "Cedar")
      app.commit_question_field!
      app.question_field_focused?.should be_false
      notes.find(id).not_nil!.body.should eq qf_lines(
        "## A {single}", "", "- [ ] Yes", "- [ ] Other: ___", "",
        "## B {single}", "", "- [x] Cedar")
    end
  end

  it "break 3: a field added above it while open does not redirect Enter" do
    with_question_app(TWO) do |app, notes, id|
      app.focus_question_field!(1)
      type_into(app, "Cedar")
      # A second writer puts a question with a field at the top, so B's
      # field is ordinal 2 now and ordinal 1 is A's Other.
      write_above(app, notes, id, "## New {single}", "", "- [ ] ___", "")
      app.commit_question_field!
      notes.find(id).not_nil!.body.should eq qf_lines(
        "## New {single}", "", "- [ ] ___", "",
        "## A {single}", "", "- [ ] Yes", "- [ ] Other: ___", "",
        "## B {single}", "", "- [x] Cedar")
    end
  end

  it "break 2: an external write that removes the field keeps the text and writes nothing" do
    with_question_app(TWO) do |app, notes, id|
      app.focus_question_field!(1)
      type_into(app, "Cedar")
      gone = qf_lines("## A {single}", "", "- [ ] Yes", "- [ ] Other: ___", "", "## B", "", "prose now")
      write_b_away(app, notes, id)
      app.commit_question_field!
      notes.find(id).not_nil!.body.should eq gone
      app.spec_qf_notice.should_not be_nil
      # Kept: the field is still open with what was typed in it.
      app.question_field_focused?.should be_true
      app.question_field_text.should eq "Cedar"
    end
  end

  it "break 2: what was typed survives a write that cannot land, and lands once it can" do
    with_question_app(TWO) do |app, notes, id|
      app.focus_question_field!(1)
      type_into(app, "Cedar")
      gone = qf_lines("## A {single}", "", "- [ ] Yes", "- [ ] Other: ___", "", "## B", "", "prose now")
      write_b_away(app, notes, id)
      app.commit_question_field!
      # The second writer puts B back, line for line.
      write_b_back(app, notes, id)
      app.commit_question_field!
      notes.find(id).not_nil!.body.should eq qf_lines(
        "## A {single}", "", "- [ ] Yes", "- [ ] Other: ___", "",
        "## B {single}", "", "- [x] Cedar")
      app.question_field_focused?.should be_false
    end
  end

  # burl-ff's N2, ruled 2026-10-05: an answer that reached the field's own
  # line from elsewhere while it was open -- here an MCP `lines` write --
  # is not overwritten by Enter. Refused, the text kept, the footer says so.
  it "N2: an answer written to the field while it is open is not overwritten" do
    with_question_app(TWO) do |app, notes, id|
      app.focus_question_field!(1)
      type_into(app, "Cedar")
      rows = app.spec_qf_rows
      rows[7] = {rows[7][0], "- [x] Juniper"}
      notes.set_body_lines(id, rows)
      app.spec_qf_reload!
      app.commit_question_field!
      notes.find(id).not_nil!.body.should end_with "- [x] Juniper"
      app.question_field_focused?.should be_true
      app.question_field_text.should eq "Cedar"
      app.spec_qf_notice.not_nil!.should contain "changed while you were typing"
    end
  end

  # burl-ff's N1, through the field: what is typed is what reopens.
  it "N1: a typed date-first answer reopens exactly" do
    with_question_app(TWO) do |app, notes, id|
      app.focus_question_field!(1)
      type_into(app, "2026-10-12 morning")
      app.commit_question_field!
      notes.find(id).not_nil!.body.should end_with "- [x] 2026-10-12 morning"
      app.focus_question_field!(1)
      app.question_field_text.should eq "2026-10-12 morning"
    end
  end

  it "break 4: an answer ending in ___ is refused, and the text is kept" do
    with_question_app(TWO) do |app, notes, id|
      app.focus_question_field!(1)
      type_into(app, "see ___")
      app.commit_question_field!
      notes.find(id).not_nil!.body.should eq TWO
      app.question_field_focused?.should be_true
      app.question_field_text.should eq "see ___"
      app.spec_qf_notice.should_not be_nil
    end
  end
end

# The frame's half of breaks 2 and 3. Each frame the open field is re-found
# by its key, so the editor draws over the field it belongs to and not
# whichever field slid into its ordinal. A field that is gone cannot stay
# open on nothing, so it closes the way Esc does: the text becomes the
# draft for that key, and comes back with the question.
describe "the question field's resync (plan 308 slice 3)" do
  it "follows its field when one is added above it" do
    with_question_app(TWO) do |app, notes, id|
      app.focus_question_field!(1)
      type_into(app, "Cedar")
      write_above(app, notes, id, "## New {single}", "", "- [ ] ___", "")
      app.resync_question_field!.should be_true
      app.spec_qf_open_ordinal.should eq 2
      app.question_field_text.should eq "Cedar"
    end
  end

  it "closes into a draft when its field is gone, and the draft comes back with it" do
    with_question_app(TWO) do |app, notes, id|
      app.focus_question_field!(1)
      type_into(app, "Cedar")
      write_b_away(app, notes, id)
      app.resync_question_field!.should be_false
      app.question_field_focused?.should be_false
      app.spec_qf_notice.should_not be_nil
      write_b_back(app, notes, id)
      app.focus_question_field!(1)
      app.question_field_text.should eq "Cedar"
    end
  end

  # ACCEPTED, and named so it is not rediscovered: the key is the
  # heading's line id, so a writer that re-mints every id -- a
  # positional whole-body write such as `Notes#set_body` (an MCP
  # `force` was one until plan 284 slice 1) --
  # leaves no key to come back to. The text is held as a draft for an id
  # that no longer exists, which this session cannot reach. Falling back
  # to the ordinal is the break this replaced.
  it "ACCEPTED: a writer that re-mints every id strands the draft" do
    with_question_app(TWO) do |app, notes, id|
      app.focus_question_field!(1)
      type_into(app, "Cedar")
      notes.set_body(id, qf_lines("## New {single}", "", "- [ ] ___", "", TWO))
      app.spec_qf_reload!
      app.resync_question_field!.should be_false
      app.focus_question_field!(2)
      app.question_field_focused?.should be_true
      app.question_field_text.should eq ""
    end
  end
end
