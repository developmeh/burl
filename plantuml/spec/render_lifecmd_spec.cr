require "./render_notefar_spec"

# Plan 318, lane-puml-lifecmd: an `activate` or `deactivate` line after a
# `|||` or `||N||` gap or a `ref` steps at its own tile, as 1.2026.8 draws
# it (08 A10, T186).
describe "a lifeline command after a gap or a ref (08 A10, T186)" do
  it "reads T186's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T186").map(&.name).should eq(%w(g01 g02 g03 g04 g05 g06 g07 n01 r01 r02 r03 r04 s3 s3r na1 p01 p02 p03 p04 p05 p06 e08 h01 h02 h03 h04 h05 h06 h07 h09 h10 d11 y01 y02 y03 y04 y05 z11 z10 z12 z13 z20 z21 z22 z23 z24))
  end

  ArrowEndsSpec.transcripts("T186").each do |t|
    it "draws every primitive of #{t.name} (T186) as 1.2026.8 does, and nothing else" do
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

  # A newpage, a group start or an else between the message and the
  # command keeps that edge's own refusal, gap or not: those anchors are
  # unmeasured as a rule (T138, T144). burl-ff's hunt 113 is the newpage
  # shape.
  {
    "A -> B ++ : call\nreturn ret\nnewpage Page2\n||45||\ndeactivate B"       => "a lifeline command after a newpage, on the message before it",
    "A -> B : m\n|||\ngroup g\nactivate B\nB -> A : r\nend"                   => "a lifeline command after a group start or else, on the message before it",
    "A -> B : m\nalt x\nA -> A : s\nelse y\n|||\nactivate A\nA -> B : n\nend" => "a lifeline command after a group start or else, on the message before it",
  }.each do |body, reason|
    it "still refuses #{reason.split(',').first} when a gap comes between too" do
      expect_raises(PlantUML::Render::Refused, reason) do
        ArrowEndsSpec.prims(ArrowEndsSpec.body(body))
      end
    end
  end

  # A close after a gap or a ref that may keep an earlier step, past a line
  # the walk to that step does not read (h08: a `return` before the gap,
  # and a life event of its participant before the gap too). 1.2026.8 draws
  # A's inner bar 5 tall; the walk does not read a return's participants,
  # so it refuses rather than guess.
  it "refuses a deactivate after a gap whose walk meets a return it cannot read (h08)" do
    expect_raises(PlantUML::Render::Refused, "a deactivate after a gap or a ref, past a line the walk to its step does not read") do
      ArrowEndsSpec.prims(ArrowEndsSpec.body("participant A\nparticipant B\nA -> B ++ : m\nreturn r\nactivate A\n|||\nactivate A\ndeactivate A\nA -> B : tail"))
    end
  end
end
