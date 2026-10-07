require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 285's backlog (Paul, 2026-10-06: "i just feel its unnecessary"):
# entering the body editor and leaving it with nothing changed writes
# nothing. On a real `App` with no window, driven by the script verbs a
# person's keys reach (`edit-body`, `escape`).
#
# ## What is measured, and why each one can see a write
#
# - `updated_at`, pinned to a year-2000 sentinel before the editor opens.
#   `notes_set_updated_at` stamps the current millisecond, so a write
#   landing in the millisecond the note was created in would be invisible
#   against an unpinned value. The pin is a direct UPDATE of `updated_at`,
#   which is not in that trigger's `UPDATE OF` list, so it fires nothing.
# - `rich_spans`, the raw column: the trigger fires on `UPDATE OF
#   rich_spans` whether or not the value changed, so a rewrite of the
#   same spans is a write.
# - The tail save being armed (`@tail_autosaver.dirty?`): what turns a
#   leave into a `Database#save` a few seconds later.
# - `merkle_roots`, every row, after the save an armed tail would make
#   (`#save_or_compact!`, which is what the frame calls when it is due).
#
# Every "nothing" example has a sibling that changes something and must
# see it, so a measurement that could not see a write fails there rather
# than passing here.
class Burl::UI::App
  def spec_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  # Through `#run_script`, one step at a time, not `#run_script_step`: the
  # former is the script path the render harness takes, and its per-step
  # compare is what marks the saver for a verb's edit. Calling the step
  # alone skips it, and a paste then looked lost to the gate (measured --
  # an artefact of the harness, not of burl).
  def spec_step(step : String) : Nil
    run_script(step)
  end

  def spec_tail_armed? : Bool
    @tail_autosaver.dirty?
  end

  def spec_body_text : String
    @body_editor.text
  end

  def spec_type(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  # Typed after the buffer's last character, so a "\n..." makes a line of
  # its own rather than splitting a stored one (whose id stays on the
  # first half).
  def spec_type_at_end(text : String) : Nil
    last = @body_editor.line_count - 1
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(last, @body_editor.line(last).size))
    spec_type(text)
  end

  def spec_detect_external_change! : Nil
    detect_external_change!
  end

  def spec_save_or_compact! : Nil
    save_or_compact!
  end
end

private SENTINEL = "2000-01-01T00:00:00.000Z"

private def with_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        yield db, Burl::Notes.new(db.db)
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# What a clean leave must not move, read straight off the database.
private record Written, updated_at : String, rich_spans : String?, roots : Array(String)

private def written(db : Burl::Database, id : Int64) : Written
  updated_at, rich_spans = db.db.query_one(
    "SELECT updated_at, rich_spans FROM notes WHERE id = ?", id, as: {String, String?})
  roots = db.db.query_all("SELECT name || ' ' || hex(hash) FROM merkle_roots ORDER BY name", as: String)
  Written.new(updated_at, rich_spans, roots)
end

private def pin_updated_at!(db : Burl::Database, id : Int64) : Nil
  db.db.exec("UPDATE notes SET updated_at = ? WHERE id = ?", SENTINEL, id)
end

# A note in `format` with `body`, the App built over it, the note
# selected, the database settled (one save, so the roots compared later
# are the ones a leave would add to, not the creation's), and
# `updated_at` pinned. Yields the app, the database and the note's id.
private def with_open_note(format : String, body : String, spans : String? = nil, &)
  with_app do |db, notes|
    note = notes.create(nil, "Leave me", body, format: format)
    notes.set_rich_spans(note.id, spans) if spans
    app = Burl::UI::App.new(notes, db)
    app.spec_select!(note.id)
    db.save
    pin_updated_at!(db, note.id)
    yield app, db, note.id, notes
  end
end

# The save the frame would make once an armed tail falls due.
private def tail_save_if_armed!(app : Burl::UI::App) : Nil
  app.spec_save_or_compact! if app.spec_tail_armed?
end

describe "leaving the body editor (plan 285 backlog: a clean leave writes nothing)" do
  {
    {"markdown", "A line.\n- [ ] an open task\n", nil},
    {"richtext", "Bold words here.", %([{"from":0,"to":4,"bold":true}])},
    {"plain", "Just text.", nil},
    {"todotxt", "2026-10-01 call Mom\n", nil},
  }.each do |(format, body, spans)|
    it "writes nothing when a #{format} note is entered and left unchanged" do
      with_open_note(format, body, spans) do |app, db, id|
        before = written(db, id)
        armed_before = app.spec_tail_armed?

        app.spec_step("edit-body")
        app.spec_step("escape")

        # Every measurement in one comparison, so a failure names all of
        # what a leave wrote rather than the first.
        armed_after = app.spec_tail_armed?
        tail_save_if_armed!(app)
        after = written(db, id)
        {tail_armed: armed_after, updated_at: after.updated_at,
         rich_spans: after.rich_spans, roots: after.roots}
          .should eq({tail_armed: armed_before, updated_at: SENTINEL,
                      rich_spans: before.rich_spans, roots: before.roots})
      end
    end
  end

  # The presence controls: the same measurements see a real edit.
  it "still saves one changed word" do
    with_open_note("markdown", "A line.\n") do |app, db, id, notes|
      before = written(db, id)
      app.spec_step("edit-body")
      app.spec_type("Changed ")
      app.spec_step("escape")

      app.spec_tail_armed?.should be_true
      notes.find(id).not_nil!.body.should eq("Changed A line.\n")
      written(db, id).updated_at.should_not eq(SENTINEL)
      tail_save_if_armed!(app)
      written(db, id).roots.should_not eq(before.roots)
    end
  end

  # The case a gate on `dirty?` could lose: the typing is already saved by
  # the debounce (`#flush_body!`, which clears dirty), so the stamp made
  # on the way out is the ONLY change, and only the stamp's own `.edited`
  # can carry it to disk. The date is matched by shape: `TODAY_OVERRIDE`
  # is a constant, read once, so an env var set here could arrive late.
  #
  # A NEW line after one burl stored: only a line this session added is
  # stamped (ADR-0031 rule 2). Typing into a stored line edits a line that
  # already has an id, and is never stamped (measured, on master too).
  # `todotxt-stamp-survives-a-midway-save` renders the same case.
  it "still saves a todo.txt line stamped on the way out, after the debounce saved the typing" do
    with_open_note("todotxt", "2026-10-01 call Mom") do |app, db, id, notes|
      app.spec_step("edit-body")
      app.spec_type_at_end("\nbuy milk")
      app.flush_body!
      notes.find(id).not_nil!.body.should eq("2026-10-01 call Mom\nbuy milk")
      pin_updated_at!(db, id)
      app.spec_step("escape")

      notes.find(id).not_nil!.body.should match(/\A2026-10-01 call Mom\n\d{4}-\d{2}-\d{2} buy milk\z/)
      written(db, id).updated_at.should_not eq(SENTINEL)
      app.spec_tail_armed?.should be_true
    end
  end

  # The markdown grammar's twin (#292): a box ticked by hand gets its
  # completion date on the way out, after the typing was saved.
  it "still saves a markdown task flushed on the way out, after the debounce saved the typing" do
    with_open_note("markdown", "") do |app, db, id, notes|
      app.spec_step("edit-body")
      app.spec_type("- [x] read the ticket")
      app.flush_body!
      saved = notes.find(id).not_nil!.body
      pin_updated_at!(db, id)
      app.spec_step("escape")

      notes.find(id).not_nil!.body.should_not eq(saved)
      written(db, id).updated_at.should_not eq(SENTINEL)
    end
  end

  # The flush a clean leave no longer makes also merged a second writer's
  # lines into the buffer. After the leave the body is not the editor's
  # any more, so the frame's own external-change poll is what has to
  # bring that line in.
  it "shows a second writer's line after a clean leave" do
    with_open_note("markdown", "Mine.\n") do |app, db, id|
      app.spec_step("edit-body")
      other = Burl::Database.open(db.path)
      begin
        Burl::Notes.new(other.db).append_body(id, "Theirs.")
      ensure
        other.close
      end
      app.spec_step("escape")
      app.spec_detect_external_change!

      app.spec_body_text.should contain("Theirs.")
    end
  end
end

# Todo (B): every buffer write on the way through the editor has to mark
# the saver, or the gate drops it. These verbs do not mark it themselves
# (`#outdent_body_lines!` says why: that is the caller's job), and both
# callers do: a key reaches them inside `#update_edit_body`'s before/after
# compare, a script step inside `#run_script`'s. No menu entry dispatches
# them. This pins the script half, since 124 render scenarios paste, cut
# or indent and then leave with no save between; the key half needs a
# window. Each is followed straight by `escape`.
describe "an edit made by an action verb survives a gated leave" do
  {
    {"paste", "A line.", ["clipboard:Pasted:", "paste"], "Pasted:A line."},
    {"cut", "Cut me.", ["select-all", "cut"], ""},
    {"indent-lines", "- item", ["indent-lines"], "    - item"},
    {"outdent-lines", "    - item", ["outdent-lines"], "- item"},
  }.each do |(verb, body, steps, want)|
    it "keeps a #{verb}" do
      with_open_note("markdown", body) do |app, db, id, notes|
        app.spec_step("edit-body")
        steps.each { |s| app.spec_step(s) }
        app.spec_body_text.should eq(want)
        app.spec_step("escape")

        notes.find(id).not_nil!.body.should eq(want)
      end
    end
  end
end
