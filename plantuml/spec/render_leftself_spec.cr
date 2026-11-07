require "./render_arrow_ends_spec"

# Plan 318, lane-puml-leftself: a leftward self-message that opens or
# closes a bar two or more deep, as 1.2026.8 draws it (08 A5 at a bar,
# T185). `ComponentRoseSelfArrow.drawLeftSide` places both legs from the
# bars open before the message and whether it opens a bar, closes one or
# neither; the number it opens or closes does not enter.
describe "a leftward self-message opening or closing a bar two or more deep (08 A5, T185)" do
  it "reads T185's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T185").map(&.name).should eq(%w(ls01 ls02 ls03 ls04))
  end

  ArrowEndsSpec.transcripts("T185").each do |t|
    it "draws every primitive of #{t.name} (T185) as 1.2026.8 does, and nothing else" do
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

  # The three shapes master refused, each with the loop's leg the jar
  # places differently from the depth after the message (probes rs1-rs3,
  # 1.2026.8 / 149874a, 2026-11-06).
  {
    {"opening a third bar ends the outgoing leg 6 left of the lifeline", "activate Bob\nA -> Bob : x\nactivate Bob\nBob <- Bob ++ : m5", "line 18,107.48 -> 59,107.48"},
    {"closing a bar with two or more open puts the tip 7 left of it", "activate B\nB -> B ++ : in1\nactivate B\nB <- B : left\ndeactivate B", "line 18,133.48 -> 58,133.48"},
    {"opening two bars at once ends the loop where one bar does", "participant A\nA <- A : left\nactivate A\nactivate A\ndeactivate A", "line 18,88.774 -> 53,88.774"},
  }.each do |what, body, leg|
    it what do
      ArrowEndsSpec.prims(ArrowEndsSpec.body(body)).should contain(leg)
    end
  end

  # The jar's tip for two bars closed at once is C - 7, the closing
  # branch's, however many close (probe L2_deact2; 08 T189).
  it "closes two bars at once with the tip 7 left of the lifeline" do
    prims = ArrowEndsSpec.prims(ArrowEndsSpec.body("A -> Bob : x\nactivate Bob\nactivate Bob\nBob <- Bob : y\ndeactivate Bob\ndeactivate Bob"))
    prims.should contain("line 24.473,120.48 -> 64.473,120.48")
  end
end
