require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# The delete guard (plan 285 DELETEGUARD, REVIEW 2060): a delete that
# would take notes under it or files on it asks first, and only Enter
# answers yes. Each of burl-ui's three ways to delete is driven here: the
# tree's Delete and Backspace rows, the context menu's Delete row, and a
# saved view's `x`.

private def dg_tracer(collected : Array(Burl::OTel::Span)) : Burl::OTel::Tracer
  Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { collected << span; nil })
end

private def dg_key_row(key : Burl::Keys::Key) : Burl::Keys::Binding
  Burl::Keys::Binding.new(Burl::Keys::Chain::TreePlain, 0, Burl::Keys::Chord.new(key), "delete")
end

# "Parent" with one child, "Filed" with one attachment, "Leaf" with
# neither, and two saved views, "Kept view" with an attachment and "Bare
# view" without. The App is made after them, so its tree and views band
# hold them all. Yields the app, the notes and the ids by name.
private def dg_with_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        ids = {} of String => Int64
        parent = notes.create(nil, "Parent", "body")
        ids["Parent"] = parent.id
        ids["Child"] = notes.create(parent.id, "Child", "body").id
        ids["Filed"] = notes.create(nil, "Filed", "body").id
        notes.attachments.add(ids["Filed"], "a.txt", "hi".to_slice)
        ids["Leaf"] = notes.create(nil, "Leaf", "body").id
        ids["Kept view"] = notes.create(nil, "Kept view", "burl", format: Burl::Note::VIEW_FORMAT).id
        notes.attachments.add(ids["Kept view"], "b.txt", "hi".to_slice)
        ids["Bare view"] = notes.create(nil, "Bare view", "notes", format: Burl::Note::VIEW_FORMAT).id
        app = Burl::UI::App.new(notes, db)
        yield app, notes, ids
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# Gone from the tree: in Deleted (plan 285 D2), or deleted for good.
private def dg_gone?(notes : Burl::Notes, id : Int64) : Bool
  notes.find(id).nil? || Burl::Deleted.deleted?(notes, id)
end

describe "the delete guard" do
  it "deletes a note with nothing under it and no files at once" do
    dg_with_app do |app, notes, ids|
      app.spec_select!(ids["Leaf"])
      app.spec_fire_key!(dg_key_row(Burl::Keys::Key::Delete))
      dg_gone?(notes, ids["Leaf"]).should be_true
      app.armed_delete_title.should eq("")
    end
  end

  {% for key in %w(Delete Backspace) %}
    it "asks before {{key.id}} deletes a note with a child, and Enter deletes both" do
      dg_with_app do |app, notes, ids|
        app.spec_select!(ids["Parent"])
        app.spec_fire_key!(dg_key_row(Burl::Keys::Key::{{key.id}}))
        dg_gone?(notes, ids["Parent"]).should be_false
        app.armed_delete_title.should eq("Parent")

        app.answer_armed_delete!(Burl::Keys::Key::Enter)
        dg_gone?(notes, ids["Parent"]).should be_true
        dg_gone?(notes, ids["Child"]).should be_true
        app.armed_delete_title.should eq("")
      end
    end
  {% end %}

  it "asks before deleting a note with a file on it" do
    dg_with_app do |app, notes, ids|
      app.spec_select!(ids["Filed"])
      app.spec_actions["delete"].call
      dg_gone?(notes, ids["Filed"]).should be_false
      app.armed_delete_title.should eq("Filed")
      app.answer_armed_delete!(Burl::Keys::Key::KpEnter)
      dg_gone?(notes, ids["Filed"]).should be_true
    end
  end

  # Delete pressed twice is the accident the guard is for, so the second
  # Delete keeps the note like any other key.
  {% for key in %w(Delete Escape Down A) %}
    it "keeps the note when {{key.id}} answers, and a later Enter does nothing" do
      dg_with_app do |app, notes, ids|
        app.spec_select!(ids["Parent"])
        app.spec_fire_key!(dg_key_row(Burl::Keys::Key::Delete))
        app.answer_armed_delete!(Burl::Keys::Key::{{key.id}})
        app.armed_delete_title.should eq("")
        app.answer_armed_delete!(Burl::Keys::Key::Enter)
        dg_gone?(notes, ids["Parent"]).should be_false
      end
    end
  {% end %}

  it "asks before the context menu's Delete row deletes, and names both inputs on the span" do
    dg_with_app do |app, notes, ids|
      app.spec_select!(ids["Parent"])
      app.spec_context_menu_action!("delete")
      dg_gone?(notes, ids["Parent"]).should be_false
      app.armed_delete_title.should eq("Parent")

      collected = [] of Burl::OTel::Span
      Burl::Trace.with_tracer(dg_tracer(collected)) do
        app.answer_armed_delete!(Burl::Keys::Key::Enter)
      end
      dg_gone?(notes, ids["Parent"]).should be_true
      action = collected.find! { |s| s.name == "burl.ui.action" }
      action.attributes["burl.ui.input"].should eq("key:Enter")
      action.attributes["burl.ui.armed_by"].should eq("menu:context")
      delete = collected.find! { |s| s.name == "burl.notes.trash" }
      delete.parent_span_id.should eq(action.span_id)
    end
  end

  it "asks before a view's x deletes a view with a file on it" do
    dg_with_app do |app, notes, ids|
      app.spec_views_x!(ids["Kept view"])
      dg_gone?(notes, ids["Kept view"]).should be_false
      app.armed_delete_title.should eq("Kept view")
      app.answer_armed_delete!(Burl::Keys::Key::Enter)
      dg_gone?(notes, ids["Kept view"]).should be_true
    end
  end

  it "deletes a view with nothing on it at once" do
    dg_with_app do |app, notes, ids|
      app.spec_views_x!(ids["Bare view"])
      dg_gone?(notes, ids["Bare view"]).should be_true
      app.armed_delete_title.should eq("")
    end
  end

  # `"delete-confirm"` is reachable by a script, so it must not be a way
  # round the question.
  it "deletes nothing on delete-confirm with no question up" do
    dg_with_app do |app, notes, ids|
      app.spec_select!(ids["Parent"])
      app.spec_actions["delete-confirm"].call
      dg_gone?(notes, ids["Parent"]).should be_false
    end
  end

  it "keeps the note when the selection moves off the armed row" do
    dg_with_app do |app, notes, ids|
      app.spec_select!(ids["Parent"])
      app.spec_fire_key!(dg_key_row(Burl::Keys::Key::Delete))
      app.disarm_delete_off_selection!
      app.armed_delete_title.should eq("Parent")

      app.spec_select!(ids["Leaf"])
      app.disarm_delete_off_selection!
      app.armed_delete_title.should eq("")
      app.spec_select!(ids["Parent"])
      app.answer_armed_delete!(Burl::Keys::Key::Enter)
      dg_gone?(notes, ids["Parent"]).should be_false
      dg_gone?(notes, ids["Leaf"]).should be_false
    end
  end

  it "keeps a view's question when the tree selection moves, since it is not about the selection" do
    dg_with_app do |app, _notes, ids|
      app.spec_select!(ids["Leaf"])
      app.spec_views_x!(ids["Kept view"])
      app.spec_select!(ids["Parent"])
      app.disarm_delete_off_selection!
      app.armed_delete_title.should eq("Kept view")
    end
  end

  it "keeps the note on a mouse press, and only on a press" do
    dg_with_app do |app, notes, ids|
      app.spec_select!(ids["Parent"])
      app.spec_context_menu_action!("delete")
      app.press_armed_delete!(false)
      app.armed_delete_title.should eq("Parent")

      app.press_armed_delete!(true)
      app.armed_delete_title.should eq("")
      app.answer_armed_delete!(Burl::Keys::Key::Enter)
      dg_gone?(notes, ids["Parent"]).should be_false
    end
  end

  it "takes the question down on escape, as every armed state does" do
    dg_with_app do |app, notes, ids|
      app.spec_select!(ids["Parent"])
      app.spec_actions["delete"].call
      app.spec_actions["escape"].call
      app.armed_delete_title.should eq("")
      app.spec_actions["delete-confirm"].call
      dg_gone?(notes, ids["Parent"]).should be_false
    end
  end
end
