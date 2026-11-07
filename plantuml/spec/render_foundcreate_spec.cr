require "./render_arrow_ends_spec"

module FoundCreateSpec
  def self.layout(body : String) : PlantUML::Render::Layout
    PlantUML::Render::Layout.compute(PlantUML.parse(ArrowEndsSpec.body(body)))
  end
end

# Plan 318, lane-puml-foundcreate: a create or a destroy on a found or lost
# message (08 T192), drawn as 1.2026.8 draws it. The create moves no head,
# though on a message at the left edge the note, always drawn on the right,
# still starts at the head's right edge.
# The destroy cuts the lifeline and draws no cross.
describe "a create or a destroy on a found or lost message (08 T192)" do
  it "reads T192's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T192").map(&.name).should eq(%w(t192a t192b t192c t192d t192e t192f t192g t192h t192i t192j t192k t192l t192m))
  end

  ArrowEndsSpec.transcripts("T192").each do |tr|
    it "draws every primitive of #{tr.name} (T192) as 1.2026.8 does, and nothing else" do
      want = tr.geometry.compact_map { |l| ArrowEndsSpec.transcript_line(l) }
      got = ArrowEndsSpec.prims(tr.source)
      left = got.dup
      want.each do |w|
        i = left.index { |g| ArrowEndsSpec.close?(g, w) }
        fail "#{tr.name}: the shard draws no #{w.inspect}; it draws #{left.inspect}" unless i
        left.delete_at(i)
      end
      left.should eq([] of String)
    end
  end

  # The fold keeps the two facts apart: `creations` moves a head, and a
  # found or lost message is never in it; `exo_creations` holds the found
  # or lost messages that took a create, for the note beside them. An index
  # counts the `!pragma teoz true` line `ArrowEndsSpec.body` writes first.
  {
    "participant A\n[-> B ** : x\nA -> B : y"                => {[] of Int32, [2]},
    "participant A\nparticipant B\nB ->] ** : x"             => {[] of Int32, [3]},
    "participant A\ncreate B\n[-> B : x\nA -> B : y"         => {[] of Int32, [3]},
    "participant A\n[-> B ** : x\nA -> B ** : y"             => {[3], [2]},
    "participant A\nparticipant B\nA -> B ** : y\n[-> B : x" => {[3], [] of Int32},
  }.each do |body, (heads, exo)|
    it "moves no head for a found or lost create, and records it apart: #{body.inspect}" do
      layout = FoundCreateSpec.layout(body)
      layout.context.activation.creations.keys.should eq(heads)
      layout.context.activation.exo_creations.to_a.should eq(exo)
    end
  end

  it "moves no head for a create on a found message, and starts a right note at the head's right edge (t192a, t192k)" do
    body = "participant A\nparticipant B\n[-> B ** : m\nnote right: n"
    FoundCreateSpec.layout(body).columns[1].created_at.should be_nil
    prims = ArrowEndsSpec.prims(ArrowEndsSpec.body(body))
    # B's head is the second head rect at the top: x 42.946, 23.1 wide.
    prims.should contain("rect x=42.946 y=10 w=23.1 h=33.068")
    # The note starts 5 right of the head's right edge, 66.046, where
    # without `**` it starts 5 right of the lifeline, 54.496.
    prims.find(&.starts_with?("path M")).not_nil!.should start_with("path M71.046,")
  end

  it "draws no cross for a destroy on a found or lost message, and still cuts the lifeline (t192e)" do
    layout = FoundCreateSpec.layout("participant A\nparticipant B\nA -> B : y\n[-> B !! : x")
    PlantUML::Render::ActivationGeometry.all_crosses(layout).should be_empty
    layout.columns[1].lifeline_to.should_not be_nil
  end

  it "still draws the cross for the same destroy on a message between two participants (control)" do
    layout = FoundCreateSpec.layout("participant A\nparticipant B\nA -> B : y\nA -> B !! : x")
    PlantUML::Render::ActivationGeometry.all_crosses(layout).map(&.participant).should eq(["B"])
  end
end
