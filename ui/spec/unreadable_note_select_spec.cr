require "./spec_helper"
require "../src/burl_ui/*"

# Plan 280 (lane-openbad), after Paul's ruling of 2026-10-31, "Open it;
# refuse the note": a notebook holding a note whose stored object cannot
# be parsed opens, and the frame must survive that note. Before this, the
# frame's guidance work parsed the object and raised past every rescue,
# which is the crash report the plan's backlog item measured.
#
# Three ways the frame reached the damaged object, all read off app.cr:
# the selected note's own guidance (`#build_guidance_view`), the guidance
# of every ancestor of the selected note (`#compute_guidance_ancestors`),
# and the mark of every note with guidance rows, selected or not
# (`#refresh_guidance_marks!`). What the person SEES is Paul's question on
# REVIEW note 989; Paul chose frame A: the note's text as usual, and
# its refusal in the footer. So this file holds no raise, nothing written
# by a selection, the footer line on that note and only on that note,
# and the edit that repairs it.
# Helpers prefixed `unr_`: every UI spec compiles into one binary, so a
# helper reopening `App` under a name another spec file defines with the
# same parameters replaces that one by load order, and a one-file run
# cannot show it (the combined check 1031u did). `unr_select!` returns a
# Bool, which the shared `spec_select!` does not.
class Burl::UI::App
  # Selects `id` and says whether the selection landed there: a row
  # under a collapsed parent is not visible, and selecting it does
  # nothing.
  def unr_select!(id : Int64) : Bool
    run_script("expand-all")
    @tree.select_item(id)
    @tree.selected_row.try(&.item.id) == id
  end

  # The frame's guidance and body work, without drawing.
  def unr_frame! : Nil
    sync_body_to_selection!
    refresh_guidance_marks_if_moved!
    guidance_view
  end

  def unr_notes : Burl::Notes
    @notes
  end

  def unr_say_status!(message : String) : Nil
    say_status!(message)
  end

  # The frames a status has been up, without drawing them.
  def unr_advance!(frames : Int32) : Nil
    @frame += frames
  end
end

# "Parent" (with guidance, two lines, children "Child A" and "Child B")
# and an unrelated "Other". Parent's live object is then swapped for an
# edge-less twin, so it names a guidance object, two blocks and two
# children and has no edges.
private def unr_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        parent = notes.create(nil, "Parent", "line one\nline two")
        child = notes.create(parent.id, "Child A", "a")
        notes.create(parent.id, "Child B", "b")
        other = notes.create(nil, "Other", "o")
        Burl::Guidance.new(db.db).set(parent.id, ["be brief"])
        db.save
        body = db.db.query_one("SELECT o.body FROM objects o JOIN note_hashes nh ON nh.hash = o.hash " \
                               "WHERE nh.note_id = ?", parent.id, as: String)
        hash = Burl::Merkle.digest(Burl::Merkle.preimage(body, [] of String))
        db.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
          Burl::Merkle.bin(hash), body.bytesize, body
        db.db.exec "UPDATE note_hashes SET hash = ? WHERE note_id = ?", Burl::Merkle.bin(hash), parent.id
        # The fixture fired: the object the frame will read does not parse.
        db.merkle.unreadable_note_reason(hash).not_nil!.should contain("edge(s)")
        app = Burl::UI::App.new(notes, db)
        yield app, db, parent.id, child.id, other.id, hash
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# What "nothing written" can see from inside the process: the damaged
# object is still the note's live hash, and no object was added.
private def unr_state(db : Burl::Database, note_id : Int64) : {String?, Int64}
  {db.merkle.hash_of(note_id), db.db.scalar("SELECT COUNT(*) FROM objects").as(Int64)}
end

describe "a frame over a note whose stored object cannot be read" do
  it "survives the damaged note selected, and writes nothing" do
    unr_app do |app, db, parent_id, _child_id, _other_id, hash|
      before = unr_state(db, parent_id)
      before[0].should eq(hash)
      app.unr_select!(parent_id).should be_true
      app.unr_frame!
      unr_state(db, parent_id).should eq(before)
      app.footer_file_details.should eq(%(note #{parent_id} "Parent" is stored in a form this burl cannot read))
      app.footer_file_error?.should be_true
    end
  end

  it "survives a child of the damaged note selected" do
    unr_app do |app, db, parent_id, child_id, _other_id, _hash|
      before = unr_state(db, parent_id)
      app.unr_select!(child_id).should be_true
      app.unr_frame!
      unr_state(db, parent_id).should eq(before)
      app.footer_file_details.should_not contain("cannot read")
      app.footer_file_error?.should be_false
    end
  end

  it "survives another note selected while the damaged one carries guidance" do
    unr_app do |app, db, parent_id, _child_id, other_id, _hash|
      before = unr_state(db, parent_id)
      app.unr_select!(other_id).should be_true
      app.unr_frame!
      unr_state(db, parent_id).should eq(before)
      app.footer_file_details.should_not contain("cannot read")
    end
  end
end

describe "editing a note whose stored object cannot be read" do
  # The way out Paul's frame A names: an edit is the person's own act, and
  # it rewrites the object from the rows. The footer line goes with the
  # damage.
  it "rewrites the object, and the footer stops refusing it" do
    unr_app do |app, db, parent_id, _child_id, _other_id, hash|
      app.unr_select!(parent_id).should be_true
      app.unr_frame!
      app.footer_file_details.should contain("cannot read")
      app.unr_notes.set_body(parent_id, "line one\nline two\nline three")
      app.unr_frame!
      db.merkle.hash_of(parent_id).should_not eq(hash)
      db.merkle.unreadable_note_reason(db.merkle.hash_of(parent_id).not_nil!).should be_nil
      app.footer_file_details.should_not contain("cannot read")
      app.footer_file_error?.should be_false
    end
  end
end

describe "the footer line for a note that cannot be read" do
  # Last in the chain, ahead of only the file line (burl-support's break
  # pass): ahead of the statuses, it hid them -- and the held and serving
  # notices with them -- for as long as the note stayed selected.
  it "gives way to a status for its frames, then comes back" do
    unr_app do |app, _db, parent_id, _child_id, _other_id, _hash|
      app.unr_select!(parent_id).should be_true
      app.unr_frame!
      line = %(note #{parent_id} "Parent" is stored in a form this burl cannot read)
      app.footer_file_details.should eq(line)
      app.unr_say_status!("copied reference")
      app.footer_file_details.should eq("copied reference")
      app.footer_file_error?.should be_false
      app.unr_advance!(Burl::UI::App::LINK_STATUS_FRAMES)
      app.footer_file_details.should eq(line)
      app.footer_file_error?.should be_true
    end
  end

  it "spells the title so a quote or a newline cannot break the line" do
    Burl::UI::Footer.unreadable_note(4, %(say "hi"\nthen)).should eq(
      %(note 4 "say \\"hi\\"\\nthen" is stored in a form this burl cannot read))
  end

  # The footer says the backend's sentence, which `burl-backend stats` and
  # burl-mcp also say (`backend/spec/unreadable_note_report_spec.cr`).
  it "is the backend's sentence, the one the CLI and burl-mcp say" do
    [{1_i64, "Parent"}, {4_i64, %(say "hi"\nthen)}].each do |(id, title)|
      Burl::UI::Footer.unreadable_note(id, title).should eq(Burl::Merkle.unreadable_note_sentence(id, title))
    end
  end
end
