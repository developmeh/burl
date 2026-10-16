require "./render_arrow_ends_spec"

# Plan 318, lane-puml-selfbar: a decorated self-message at an activation
# bar, as 1.2026.8 draws it (08 A5a at a bar, T156). The Java's area
# (`CommunicationTileSelf.java:129-157`) is recovered from the loop the
# bar hooks place for a plain arrow, and ComponentRoseSelfArrow's
# arithmetic runs on it unchanged.
describe "a decorated self-message at an activation bar (08 A5a, T156)" do
  it "reads T156's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T156").map(&.name).should eq(%w(b001 b002 b003 b005 b033 b073 b098 b104))
  end

  ArrowEndsSpec.transcripts("T156").each do |t|
    it "draws every primitive of #{t.name} (T156) as 1.2026.8 does, and nothing else" do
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

  # The leftward cross's offset is the one place the level enters
  # (`ComponentRoseSelfArrow.java:214-219`). At depths 1 and 2 the jar
  # draws it at the same x: the level's indent and the outgoing leg's
  # start move together (b073, b074).
  it "places a leftward cross where the jar does at depths 1 and 2 (b073, b074)" do
    want = ["line 51.55,70.774 -> 61.55,80.774 w=2", "line 51.55,80.774 -> 61.55,70.774 w=2"]
    {"activate A", "activate A\nactivate A"}.each do |bars|
      ArrowEndsSpec.prims(ArrowEndsSpec.body("participant B\n#{bars}\nA <-x A : s")).select(&.ends_with?(" w=2")).should eq(want)
    end
  end
end
