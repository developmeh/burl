require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# DELETEINPUT (plan 285): a delete made in burl-ui leaves a
# `burl.ui.action` span saying which input asked for it, and that span
# is the parent of the `burl.notes.trash` it caused (the move into
# Deleted, plan 285 D2). Without it, a
# delete in Tempo names the note and not the key or menu row, and two
# accidental deletes on 2026-12-02 could not be traced to either.
#
# The views band's `x` (`views:x`) is not driven here: reaching it needs
# the band's hit test, which needs a window. Its wiring is one line in
# `#handle_views_band_click`.

private def di_tracer(collected : Array(Burl::OTel::Span)) : Burl::OTel::Tracer
  Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { collected << span; nil })
end

# Two top-level notes with nothing under them, and an App over them with
# the first selected. A leaf deletes at once; a note with children asks
# first (delete_guard_spec.cr). Yields the two ids.
private def di_with_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        ids = {"First", "Second"}.map { |title| notes.create(nil, title, "body").id }
        app = Burl::UI::App.new(notes, db)
        app.spec_select!(ids[0])
        yield app, notes, ids[0], ids[1]
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def di_key_row(key : Burl::Keys::Key) : Burl::Keys::Binding
  Burl::Keys::Binding.new(Burl::Keys::Chain::TreePlain, 0, Burl::Keys::Chord.new(key), "delete")
end

# The one action span, and the delete span it must parent.
private def di_pair(collected : Array(Burl::OTel::Span)) : {Burl::OTel::Span, Burl::OTel::Span}
  actions = collected.select { |s| s.name == "burl.ui.action" }
  deletes = collected.select { |s| s.name == "burl.notes.trash" }
  actions.size.should eq(1)
  deletes.size.should eq(1)
  {actions.first, deletes.first}
end

describe "DELETEINPUT: the input that asked for a delete" do
  {% for key in %w(Delete Backspace) %}
    it "names key:{{key.id}} when the {{key.id}} row deletes, and parents burl.notes.trash" do
      di_with_app do |app, notes, id, _second|
        collected = [] of Burl::OTel::Span
        Burl::Trace.with_tracer(di_tracer(collected)) do
          app.spec_fire_key!(di_key_row(Burl::Keys::Key::{{key.id}}))
        end

        Burl::Deleted.deleted?(notes, id).should be_true
        action, delete = di_pair(collected)
        action.attributes["burl.ui.action"].should eq("delete")
        action.attributes["burl.ui.input"].should eq("key:{{key.id}}")
        delete.parent_span_id.should eq(action.span_id)
        delete.trace_id.should eq(action.trace_id)
      end
    end
  {% end %}

  it "names menu:context when the context menu's Delete row deletes" do
    di_with_app do |app, notes, id, _second|
      collected = [] of Burl::OTel::Span
      Burl::Trace.with_tracer(di_tracer(collected)) do
        app.spec_context_menu_action!("delete")
      end

      Burl::Deleted.deleted?(notes, id).should be_true
      action, delete = di_pair(collected)
      action.attributes["burl.ui.input"].should eq("menu:context")
      delete.parent_span_id.should eq(action.span_id)
    end
  end

  # A scripted step reaches the action table with no key or menu around
  # it. It must say so rather than inherit a stale input.
  it "names other for an action run outside a key or a menu, after a key delete" do
    di_with_app do |app, notes, first, second|
      app.spec_fire_key!(di_key_row(Burl::Keys::Key::Delete))
      Burl::Deleted.deleted?(notes, first).should be_true
      collected = [] of Burl::OTel::Span
      Burl::Trace.with_tracer(di_tracer(collected)) do
        app.spec_actions["delete"].call
      end

      Burl::Deleted.deleted?(notes, second).should be_true
      action, _ = di_pair(collected)
      action.attributes["burl.ui.input"].should eq("other")
    end
  end
end
