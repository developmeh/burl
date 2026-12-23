require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 430, slice 0: the in-app call path for burl's verbs, a `verb:`
# script step read off `Burl::Verbs::REGISTRY`. A verb with a gesture runs
# as that gesture, so it gets the gesture's undo (coordinator, 2026-11-18).
#
# Each example's comment says what was predicted before it first ran.
class Burl::UI::App
  def vb_step(step : String) : Nil
    run_script(step)
  end

  def vb_undo! : Nil
    @actions["undo"].call
  end
end

# A verb only this spec registers, for the path a verb with no gesture
# takes: it appends "!" to a note's title through `Notes#rename`.
private class VbShout
  include Burl::Verbs::VerbForward

  SPEC = Burl::Verbs::Spec.new(
    name: "spec.shout", pattern: "Shout {id: note}", tool: "burl_spec_shout", title: "Shout", description: "Spec only.",
    params: [Burl::Verbs::Param.new("id", Burl::Verbs::Kind::Note, "Note id")],
    writes: true, sent: false, guards: "id", result: Burl::Verbs::Kind::Note,
    doc: Burl::Verbs::Doc.new(summary: "Appends !.", writes: "The title.", preview: "Nothing."))

  def verb_spec : Burl::Verbs::Spec
    SPEC
  end

  def run(notes : Burl::Notes, args : Burl::Verbs::Args) : Burl::Verbs::Done
    id = args.note(notes, "id")
    title = notes.find(id).not_nil!.title
    raise Burl::Verbs::Refused.new("already shouting") if title.ends_with?('!')
    notes.rename(id, title + "!")
    Burl::Verbs.done(notes, id, [id], {"id" => id})
  end

  def undo(notes : Burl::Notes, undo : JSON::Any) : Nil
    raise Burl::Verbs::Refused.new("spec only")
  end

  def preview(notes : Burl::Notes, args : Burl::Verbs::Args) : Burl::Verbs::Preview
    Burl::Verbs::Preview.new([] of Burl::Verbs::Change, [] of String)
  end
end

private def with_verb_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    db = Burl::Database.create(File.join(dir, "verbs.burl"))
    begin
      notes = Burl::Notes.new(db.db)
      yield db, notes
    ensure
      db.close
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the verb: script step (plan 430, slice 0)" do
  it "renames a note as the rename field does, with an undo" do
    # Predicted: "Weekly review" stored; one undo puts "Draft" back.
    with_verb_app do |db, notes|
      notes.create(nil, "Other")
      note = notes.create(nil, "Draft")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.vb_step("verb:note.retitle:id=#{note.id};title=Weekly review;")
      notes.find(note.id).not_nil!.title.should eq("Weekly review")
      app.vb_undo!
      notes.find(note.id).not_nil!.title.should eq("Draft")
    end
  end

  it "keeps the field's rules: a title that folds to nothing leaves the old one" do
    # Predicted: the gesture's quiet refusal, not the MCP's error.
    with_verb_app do |db, notes|
      note = notes.create(nil, "Kept")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.vb_step("verb:note.retitle:id=#{note.id};title=   ;")
      notes.find(note.id).not_nil!.title.should eq("Kept")
    end
  end

  it "archives a note as the archive pressed twice does, with an undo" do
    # Predicted: archived after the step, live again after one undo.
    with_verb_app do |db, notes|
      notes.create(nil, "Other")
      note = notes.create(nil, "Done")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.vb_step("verb:note.archive:id=#{note.id};")
      notes.find(note.id).not_nil!.archived?.should be_true
      app.vb_undo!
      notes.find(note.id).not_nil!.archived?.should be_false
    end
  end

  it "refuses, by the verb's name, a value cut in two by a comma" do
    # Predicted: Malformed naming note.retitle and the missing ';', and
    # the title unchanged.
    with_verb_app do |db, notes|
      note = notes.create(nil, "Draft")
      db.save
      app = Burl::UI::App.new(notes, db)
      expect_raises(Burl::UI::VerbStep::Malformed, "note.retitle's arguments have no closing ';'") do
        app.vb_step("verb:note.retitle:id=#{note.id};title=Plans, notes;")
      end
      notes.find(note.id).not_nil!.title.should eq("Draft")
    end
  end

  it "takes a comma written \\, in a value (plan 430 backlog (b))" do
    # Predicted before the change: Malformed, since the script split the
    # step at the comma and the backslash went with the first half.
    with_verb_app do |db, notes|
      note = notes.create(nil, "Draft")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.vb_step("verb:note.retitle:id=#{note.id};title=Plans\\, notes;")
      notes.find(note.id).not_nil!.title.should eq("Plans, notes")
    end
  end

  it "refuses the first half of a cut value on its own, before any step after it runs" do
    # Predicted: Malformed from the parse alone. Without the ';' check the
    # half "Plans" parses and would be written, and only the stray second
    # half stops the script, by exiting (mutant M9).
    expect_raises(Burl::UI::VerbStep::Malformed, "note.retitle's arguments have no closing ';'") do
      Burl::UI::VerbStep.parse("verb:note.retitle:id=1;title=Plans")
    end
    Burl::UI::VerbStep.parse("verb:note.retitle:id=1;title=Plans;")[1]["title"].as_s.should eq("Plans")
  end

  it "refuses an unknown verb, an unknown parameter, a note the tree does not hold and a repeated key" do
    with_verb_app do |db, notes|
      note = notes.create(nil, "Draft")
      db.save
      app = Burl::UI::App.new(notes, db)
      expect_raises(Burl::UI::VerbStep::Malformed, %(no verb named "note.rename")) do
        app.vb_step("verb:note.rename:id=#{note.id};")
      end
      expect_raises(Burl::UI::VerbStep::Malformed, %(note.retitle takes no "name")) do
        app.vb_step("verb:note.retitle:id=#{note.id};name=x;")
      end
      expect_raises(Burl::UI::VerbStep::Malformed, "no note 999 in the tree") do
        app.vb_step("verb:note.retitle:id=999;title=x;")
      end
      expect_raises(Burl::UI::VerbStep::Malformed, "title is given twice") do
        app.vb_step("verb:note.retitle:id=#{note.id};title=A;title=B;")
      end
      notes.find(note.id).not_nil!.title.should eq("Draft")
    end
  end

  it "runs a verb with no gesture through its own call" do
    # Predicted: "Loud!" after one step; a second is refused by the verb
    # and leaves it as it is.
    with_verb_app do |db, notes|
      note = notes.create(nil, "Loud")
      db.save
      Burl::Verbs::REGISTRY << VbShout.new
      begin
        app = Burl::UI::App.new(notes, db)
        app.vb_step("verb:spec.shout:id=#{note.id};")
        notes.find(note.id).not_nil!.title.should eq("Loud!")
        app.vb_step("verb:spec.shout:id=#{note.id};")
        notes.find(note.id).not_nil!.title.should eq("Loud!")
      ensure
        Burl::Verbs::REGISTRY.pop
      end
    end
  end

  it "names only registered verbs among the ones that run as a gesture" do
    Burl::UI::VerbStep::GESTURED.each { |name| Burl::Verbs.find(name).should_not be_nil }
  end
end
