require "./render_arrow_ends_spec"

# Plan 318, lane-puml-multicast: a multicast, `A -> B & C`, as 1.2026.8
# draws it (08 A5e, T184): one label-less copy of the message's arrow for
# each extra receiver, 2 apart, from lifeline to lifeline, adding nothing
# to the layout except the ink that can lengthen the body.
describe "a multicast message (08 A5e, T184)" do
  it "reads T184's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T184").map(&.name).should eq(%w(m01 m02 m03 m04 m05 m06 m07 m08 m09 m10 m11 m12 m13 m14 m15 m16 m17 m18 m20 m21 m22 m23 m24 m25 m26 m27 m28 m29 m30))
  end

  ArrowEndsSpec.transcripts("T184").each do |t|
    it "draws every primitive of #{t.name} (T184) as 1.2026.8 does, and nothing else" do
      # 1.2026.8 draws a group's frame rect twice and the shard once, the
      # convention svg-judge's `oracle_frames.py` undoes; m16 is in a group.
      want = t.geometry.compact_map { |l| ArrowEndsSpec.transcript_line(l) }.uniq { |l| l.starts_with?("rect") ? l : l.object_id }
      got = ArrowEndsSpec.prims(t.source)
      left = got.dup
      want.each do |w|
        i = left.index { |g| ArrowEndsSpec.close?(g, w) }
        fail "#{t.name}: the shard draws no #{w.inspect}; it draws #{left.inspect}" unless i
        left.delete_at(i)
      end
      left.should be_empty
    end
  end

  # The canvas is not a primitive, so the transcripts' `SVG W x H` line is
  # checked on its own: the ink rule changes only the height.
  ArrowEndsSpec.transcripts("T184").each do |t|
    it "sizes #{t.name}'s canvas as 1.2026.8 does (T184)" do
      size = t.geometry.first.match!(/\ASVG (\S+) x (\S+)\z/)
      ArrowEndsSpec.svg(t.source)[/viewBox="0 0 (\S+) (\S+)"/].should eq(%(viewBox="0 0 #{size[1]} #{size[2]}"))
    end
  end

  it "draws one label-less arrow per extra receiver, the k-th 2k below the message's, before it (T184 m02)" do
    src = "participant A\nparticipant B\nparticipant C\nparticipant D\nA -> B & C & D : m"
    drawn = ArrowEndsSpec.prims(ArrowEndsSpec.body(src)).reject { |l| l.includes?("dashed") || l.starts_with?("rect") || l =~ /\Atext x=\S+ y=\S+ [A-D]\z/ }
    drawn.should eq(["polygon 78.602,73.774,88.602,77.774,78.602,81.774,82.602,77.774 fill=#181818", "line 21.473,77.774 -> 84.602,77.774",
                     "polygon 112.136,75.774,122.136,79.774,112.136,83.774,116.136,79.774 fill=#181818", "line 21.473,79.774 -> 118.136,79.774",
                     "polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818", "line 21.473,75.774 -> 51.628,75.774",
                     "text x=28.473 y=69.965 m"])
  end

  it "draws a self-message's receivers no arrow: B's lifeline is the only line at x 71.473 (T184 m14)" do
    lines = ArrowEndsSpec.prims(ArrowEndsSpec.body("participant A\nparticipant B\nA -> A & B : m")).select(&.starts_with?("line"))
    lines.select(&.includes?("71.473")).should eq(["line 71.473,44.068 -> 71.473,106.774 dashed w=0.5"])
  end

  it "starts the extra arrow on an activated sender's lifeline, not its bar's edge (T184 m05)" do
    lines = ArrowEndsSpec.prims(ArrowEndsSpec.body("participant A\nparticipant B\nparticipant C\nactivate A\nA -> B & C : m")).select { |l| l.starts_with?("line") && !l.includes?("dashed") }
    lines.should eq(["line 21.473,77.774 -> 84.602,77.774", "line 26.473,75.774 -> 51.628,75.774"])
  end

  it "lengthens the body to the lowest extra head plus 10 when the multicast is drawn last (T184 m17's rule, three extra receivers)" do
    src = "participant A\nparticipant B\nparticipant C\nparticipant D\nparticipant E\nA -> B & C & D & E : m"
    ArrowEndsSpec.prims(ArrowEndsSpec.body(src)).first.should eq("line 21.473,44.068 -> 21.473,95.774 dashed w=0.5")
  end

  it "counts a slanted head's level shape at its dropped tip, not its turned points (T184 m21)" do
    src = "participant A\nparticipant B\nparticipant C\nparticipant D\nparticipant E\nA ->(10) B & C & D & E : m"
    ArrowEndsSpec.prims(ArrowEndsSpec.body(src)).first.should eq("line 21.473,44.068 -> 21.473,105.774 dashed w=0.5")
  end

  it "adds no ink for a hidden multicast (T184 m20)" do
    src = "participant A\nparticipant B\nparticipant C\nparticipant D\nparticipant E\nA -[hidden]> B & C & D & E : m"
    ArrowEndsSpec.prims(ArrowEndsSpec.body(src)).first.should eq("line 21.473,44.068 -> 21.473,93.774 dashed w=0.5")
  end

  it "refuses a multicast to a receiver hide unlinked drops: 1.2026.8 crashes on it (A5e)" do
    expect_raises(PlantUML::Render::Refused, "a multicast to a participant that hide unlinked leaves out, which crashes the reference implementation") do
      ArrowEndsSpec.svg(ArrowEndsSpec.body("hide unlinked\nparticipant A\nparticipant B\nparticipant C\nA -> B & C : m"))
    end
  end
end
