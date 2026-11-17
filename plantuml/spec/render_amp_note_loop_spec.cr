require "./spec_helper"
require "../src/plantuml/render"

# The `&` runs the picture oracle loops on (plan 1354, M9;
# `render/amp_note_loop.cr`). Each probe in `fixtures/amp-note-loop/` is
# named for what the shard does with it: `crash-*` is refused, naming the
# note's line, and `draw-*` and `maybe-*` are not refused by this check.
# On 1.2026.9 and 1.2026.10 every `crash-*` probe stops with `Infinite
# Loop?` and every `draw-*` one draws; `maybe-note-over-several` loops on
# both too (measured 2026-11-17), and is drawn by the ruling that a MAYBE
# draws. `oracle_features.cr` holds the pinned jar to those verdicts.
module AmpNoteLoopSpec
  DIR = Path[__DIR__, "fixtures", "amp-note-loop"]

  def self.probes(prefix : String) : Array(String)
    Dir.glob((DIR / "#{prefix}-*.puml").to_s).map { |f| File.basename(f, ".puml") }.sort
  end

  def self.diagram(name : String) : PlantUML::Diagram
    PlantUML.parse(File.read(DIR / "#{name}.puml"))
  end

  def self.crash(name : String) : {Int32, Int32}?
    d = diagram(name)
    PlantUML::Render::AmpNoteLoop.crash(d, PlantUML::UnlinkedFold.columns(d).map(&.id))
  end
end

describe "an & note whose run partner moves its own column" do
  it "has a probe of each kind" do
    {"crash", "draw", "maybe"}.map { |k| AmpNoteLoopSpec.probes(k).size }.should eq({6, 4, 1})
  end

  AmpNoteLoopSpec.probes("crash").each do |name|
    it "refuses #{name}, naming the note's line" do
      d = AmpNoteLoopSpec.diagram(name)
      note = d.notes.first
      ex = expect_raises(PlantUML::Render::Refused) { PlantUML::Render::Layout.compute(d) }
      {ex.construct, ex.line_number}.should eq({PlantUML::Render::AmpNoteLoop::REASON, note.line_number})
    end
  end

  {"draw", "maybe"}.each do |kind|
    AmpNoteLoopSpec.probes(kind).each do |name|
      it "does not refuse #{name}" do
        AmpNoteLoopSpec.crash(name).should be_nil
      end
    end
  end

  # The control for the exception: the same pair with the note over its
  # participant instead of left of it loops, so the exception is what
  # lets the `draw-` probe draw.
  it "refuses a note over the participant its partner starts at, and not one left of it" do
    over = AmpNoteLoopSpec.diagram("crash-message-starting-at-note")
    left = AmpNoteLoopSpec.diagram("draw-note-left-of-partner-start")
    over.notes.first.position.should eq(PlantUML::NotePosition::Over)
    left.notes.first.position.should eq(PlantUML::NotePosition::LeftOf)
    AmpNoteLoopSpec.crash("crash-message-starting-at-note").should_not be_nil
    AmpNoteLoopSpec.crash("draw-note-left-of-partner-start").should be_nil
  end
end
