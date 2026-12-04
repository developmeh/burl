require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# The Deleted section in burl-ui (plan 285 DELETEGUARD D2): Delete moves
# a note into Deleted, a note already there is deleted for good, the
# section itself is emptied, and Restore puts a note back. Each answer
# that removes anything asks first. The words are `DeletedWords`', which
# wait on REVIEW 2078, so the examples compare against that module rather
# than against literal text.

private def ds_key_row(key : Burl::Keys::Key) : Burl::Keys::Binding
  Burl::Keys::Binding.new(Burl::Keys::Chain::TreePlain, 0, Burl::Keys::Chord.new(key), "delete")
end

# "Parent" with one child, "Leaf", and a saved view. Yields the app, the
# notes and the ids by name.
private def ds_with_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        ids = {} of String => Int64
        ids["Parent"] = notes.create(nil, "Parent", "body").id
        ids["Child"] = notes.create(ids["Parent"], "Child", "body").id
        ids["Leaf"] = notes.create(nil, "Leaf", "body").id
        ids["View"] = notes.create(nil, "View", "burl", format: Burl::Note::VIEW_FORMAT).id
        app = Burl::UI::App.new(notes, db)
        yield app, notes, ids
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def ds_section(notes : Burl::Notes) : Int64
  notes.resolve_stable_id(Burl::Deleted::SECTION_STABLE_ID).not_nil!
end

describe "the Deleted section in burl-ui" do
  it "moves a leaf into Deleted on Delete, says so, and undo brings it back editable" do
    ds_with_app do |app, notes, ids|
      app.spec_select!(ids["Leaf"])
      app.spec_fire_key!(ds_key_row(Burl::Keys::Key::Delete))
      Burl::Deleted.deleted?(notes, ids["Leaf"]).should be_true
      app.spec_status.should eq(Burl::UI::DeletedWords.moved("Leaf"))

      app.spec_undo!
      Burl::Deleted.deleted?(notes, ids["Leaf"]).should be_false
      notes.find(ids["Leaf"]).not_nil!.archived?.should be_false
    end
  end

  # F1 (ADR-0066): a delete sets `deleted` and leaves `archived` alone, and
  # the footer and the editor ask the field, as D2's frame
  # delete-view-in-deleted draws it. The section is in Deleted too.
  it "shows a note in Deleted, and the section, read-only, and the note editable again once restored" do
    ds_with_app do |app, notes, ids|
      app.spec_select!(ids["Leaf"])
      app.footer_read_only?.should be_false
      app.spec_fire_key!(ds_key_row(Burl::Keys::Key::Delete))
      notes.find(ids["Leaf"]).not_nil!.archived?.should be_false

      app.spec_reveal_select!(ids["Leaf"])
      app.footer_read_only?.should be_true
      app.spec_select!(ds_section(notes))
      app.footer_read_only?.should be_true

      app.spec_undo!
      app.spec_select!(ids["Leaf"])
      app.footer_read_only?.should be_false
    end
  end

  it "moves a note with a child into Deleted on Enter, after asking" do
    ds_with_app do |app, notes, ids|
      app.spec_select!(ids["Parent"])
      app.spec_fire_key!(ds_key_row(Burl::Keys::Key::Delete))
      Burl::Deleted.deleted?(notes, ids["Parent"]).should be_false
      app.answer_armed_delete!(Burl::Keys::Key::Enter)
      Burl::Deleted.deleted?(notes, ids["Parent"]).should be_true
      Burl::Deleted.deleted?(notes, ids["Child"]).should be_true
      # Every note in Deleted, not every delete (REVIEW 2078 Q2).
      app.spec_section_count(ds_section(notes)).should eq(2)
      app.spec_section_count(ids["Parent"]).should be_nil
    end
  end

  it "asks before deleting a leaf already in Deleted, and Enter deletes it for good" do
    ds_with_app do |app, notes, ids|
      app.spec_select!(ids["Leaf"])
      app.spec_fire_key!(ds_key_row(Burl::Keys::Key::Delete))
      app.spec_reveal_select!(ids["Leaf"])
      app.spec_fire_key!(ds_key_row(Burl::Keys::Key::Delete))
      notes.find(ids["Leaf"]).should_not be_nil
      app.armed_delete_title.should eq("Leaf")

      app.answer_armed_delete!(Burl::Keys::Key::Enter)
      notes.find(ids["Leaf"]).should be_nil

      # For good: no undo brings it back, not even the delete's own.
      app.spec_undo!
      notes.find(ids["Leaf"]).should be_nil
    end
  end

  it "keeps a note in Deleted when any key but Enter answers the for-good question" do
    ds_with_app do |app, notes, ids|
      app.spec_select!(ids["Leaf"])
      app.spec_fire_key!(ds_key_row(Burl::Keys::Key::Delete))
      app.spec_reveal_select!(ids["Leaf"])
      app.spec_fire_key!(ds_key_row(Burl::Keys::Key::Delete))
      app.answer_armed_delete!(Burl::Keys::Key::Delete)
      notes.find(ids["Leaf"]).should_not be_nil
    end
  end

  it "asks before emptying Deleted, from its menu row, and Enter empties it" do
    ds_with_app do |app, notes, ids|
      app.spec_select!(ids["Parent"])
      app.spec_actions["delete"].call
      app.answer_armed_delete!(Burl::Keys::Key::Enter)
      section = ds_section(notes)
      app.spec_select!(section)
      app.spec_context_menu_action!("empty-deleted")
      notes.find(ids["Parent"]).should_not be_nil
      app.armed_delete_title.should eq("Deleted")

      app.answer_armed_delete!(Burl::Keys::Key::Enter)
      notes.find(ids["Parent"]).should be_nil
      notes.find(ids["Child"]).should be_nil
      notes.find(section).should_not be_nil
      app.spec_status.should eq(Burl::UI::DeletedWords.emptied(2))
      # The section note stays in the file, and its row goes (2078 Q3).
      app.spec_tree_ids.should contain(section)
      app.spec_row_ids.should_not contain(section)
    end
  end

  it "empties nothing from empty-deleted on a note that is not the section" do
    ds_with_app do |app, _notes, ids|
      app.spec_select!(ids["Parent"])
      app.spec_actions["empty-deleted"].call
      app.armed_delete_title.should eq("")
    end
  end

  it "restores a note to its old place from its menu row, and undo puts it back in Deleted" do
    ds_with_app do |app, notes, ids|
      app.spec_reveal_select!(ids["Child"])
      app.spec_actions["delete"].call
      app.spec_reveal_select!(ids["Child"])
      app.spec_context_menu_actions.first.should eq("restore-deleted")

      app.spec_context_menu_action!("restore-deleted")
      notes.find(ids["Child"]).not_nil!.parent_id.should eq(ids["Parent"])
      notes.find(ids["Child"]).not_nil!.archived?.should be_false
      app.spec_status.should eq(Burl::UI::DeletedWords.restored("Child", "Parent"))

      app.spec_undo!
      Burl::Deleted.deleted?(notes, ids["Child"]).should be_true
    end
  end

  it "offers Restore only at the top of Deleted, and Empty Deleted only on the section, above Delete" do
    ds_with_app do |app, notes, ids|
      app.spec_select!(ids["Parent"])
      app.spec_context_menu_actions.should_not contain("restore-deleted")
      app.spec_context_menu_actions.should_not contain("empty-deleted")

      app.spec_actions["delete"].call
      app.answer_armed_delete!(Burl::Keys::Key::Enter)
      app.spec_reveal_select!(ids["Child"])
      app.spec_context_menu_actions.should_not contain("restore-deleted")

      app.spec_select!(ds_section(notes))
      actions = app.spec_context_menu_actions
      actions.last(2).should eq(["empty-deleted", "delete"])
    end
  end

  it "moves a view into Deleted on its x, and the band stops drawing it" do
    ds_with_app do |app, notes, ids|
      app.spec_view_note_ids.should contain(ids["View"])
      app.spec_views_x!(ids["View"])
      Burl::Deleted.deleted?(notes, ids["View"]).should be_true
      app.spec_view_note_ids.should_not contain(ids["View"])
    end
  end

  it "shows a trashed view as a row in Deleted, and Restore puts it back in the band" do
    ds_with_app do |app, notes, ids|
      app.spec_views_x!(ids["View"])
      app.spec_tree_ids.should contain(ids["View"])
      app.spec_reveal_select!(ids["View"])
      app.spec_context_menu_actions.first.should eq("restore-deleted")

      app.spec_context_menu_action!("restore-deleted")
      Burl::Deleted.deleted?(notes, ids["View"]).should be_false
      app.spec_tree_ids.should_not contain(ids["View"])
      app.spec_view_note_ids.should contain(ids["View"])
      app.spec_status.should eq(Burl::UI::DeletedWords.restored_view("View"))
    end
  end

  it "deletes a trashed view for good from its row in Deleted, after asking" do
    ds_with_app do |app, notes, ids|
      app.spec_views_x!(ids["View"])
      app.spec_reveal_select!(ids["View"])
      app.spec_fire_key!(ds_key_row(Burl::Keys::Key::Delete))
      app.armed_delete_title.should eq("View")
      app.answer_armed_delete!(Burl::Keys::Key::Enter)
      notes.find(ids["View"]).should be_nil
    end
  end
end
