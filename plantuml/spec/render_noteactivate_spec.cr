require "./render_arrow_ends_spec"

# Plan 318, lane-puml-noteactivate: the bar an `activate` line opens after a
# note, on a message that already activates the participant before the
# note, starts at the line's own tile (08 A12a's last paragraph, T190).
describe "an activate after a note on a message that already activates it (08 A12a, T190)" do
  it "reads T190's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T190").map(&.name).should eq(%w(p01 p02 p03 p04 p11 p13 p14 p15 p18 p24 p27))
  end

  ArrowEndsSpec.transcripts("T190").each do |t|
    it "draws every primitive of #{t.name} (T190) as 1.2026.8 does, and nothing else" do
      want = t.geometry.compact_map { |l| ArrowEndsSpec.transcript_line(l) }
      got = ArrowEndsSpec.prims(t.source)
      want.size.should eq(got.size)
      left = got.dup
      want.each do |w|
        i = left.index { |g| ArrowEndsSpec.close?(g, w) }
        fail "#{t.name}: the shard draws no #{w.inspect}; it draws #{left.inspect}" unless i
        left.delete_at(i)
      end
    end
  end

  # The population source the refusal was named on (pop25013 g52, and
  # dly's d272 without its delay): run to the foot of the body, the bar is
  # 10 tall, which is where "10 tall at the next tile" came from.
  it "draws g52's red bar 10 tall at the note's bottom, from the jar's SVG" do
    bars = ArrowEndsSpec.prims(ArrowEndsSpec.body("participant A\nparticipant B\nparticipant C\nA -> B ++ : m\nnote over A : n\nactivate B #red"))
      .select { |l| l.starts_with?("rect") && l.includes?(" w=10 ") }
    bars.should eq(["rect x=65.672 y=75.774 w=10 h=55.706", "rect x=70.672 y=121.48 w=10 h=10"])
  end

  # Under a `...`, the bar starts in the break and draws only its piece
  # after it (p31), as `pieces` already gives.
  it "draws only the piece after a delay of a bar opened after a note (p31)" do
    bars = ArrowEndsSpec.prims(ArrowEndsSpec.body("participant A\nparticipant B\nparticipant C\nA -> B ++ : m\nnote over A : n\nactivate B\n...\nA -> B : z"))
      .select { |l| l.starts_with?("rect") && l.includes?(" w=10 ") }
    bars.should eq(["rect x=65.672 y=75.774 w=10 h=45.706", "rect x=65.672 y=149.48 w=10 h=41.706", "rect x=70.672 y=149.48 w=10 h=41.706"])
  end
end
