require "./render_notefar_spec"

# Plan 318, lane-puml-notepast: a note past a lifeline command or another
# note, and a note on a ref (08 A13f, T174).
describe "a note past a lifeline command or another note, and a note on a ref (08 A13f, T174)" do
  it "reads T174's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T174").map(&.name).should eq(%w(a01 a03 a07 b01 o01 o03 r01 r02 r04 r11))
  end

  ArrowEndsSpec.transcripts("T174").each do |t|
    it "draws every primitive of #{t.name} (T174) as 1.2026.8 does, and nothing else" do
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

  # On a self-message too, a bar closed under a note below the message ends
  # 5 below the note: 60.706 tall in 1.2026.8 (probe b04; b01 above is the
  # same between two columns).
  it "ends a self-message's bar 5 below a note under it when deactivate closes it (b04)" do
    body = "participant A\nparticipant B\nparticipant C\nB -> B ++ : m\nnote bottom : n\ndeactivate B"
    bars = ArrowEndsSpec.prims(ArrowEndsSpec.body(body)).select(&.matches?(/^rect .* w=10 /))
    bars.size.should eq(1)
    bars.first.should end_with(" h=60.706")
  end

  # A note taller than its ref hangs below the ref's row, and the lifelines
  # run to 10 below the note: 178.774 in 1.2026.8, where the row alone ends
  # them at 142.824 (probe r07). A message after the ref still starts under
  # the ref, its arrow at 156.53 (probe h04).
  it "ends the lifelines 10 below a note that hangs below its ref (r07)" do
    lines = ArrowEndsSpec.prims(ArrowEndsSpec.body("participant A\nparticipant B\nparticipant C\nA -> B : m\nref over B : r\nnote right : one\\ntwo\\nthree\\nfour"))
    lines.select(&.matches?(/^line 21\.473,44\.068 -> 21\.473,[\d.]+ dashed w=0\.5$/)).should eq(["line 21.473,44.068 -> 21.473,178.774 dashed w=0.5"])
  end

  # An rnote's rectangle ends the body 9 below it, not 10: four lines draw
  # the rectangle to 166.774 and the lifelines to 175.774 in 1.2026.8
  # (support's probe h17 on the left; the right is the same).
  it "ends the lifelines 9 below an rnote that hangs below its ref" do
    lines = ArrowEndsSpec.prims(ArrowEndsSpec.body("participant A\nparticipant B\nparticipant C\nA -> B : m\nref over B : r\nrnote right : one\\ntwo\\nthree\\nfour"))
    lines.select(&.matches?(/^line 21\.473,44\.068 -> 21\.473,[\d.]+ dashed w=0\.5$/)).should eq(["line 21.473,44.068 -> 21.473,175.774 dashed w=0.5"])
  end

  it "starts a message after the ref under the ref, not under its note (h04)" do
    lines = ArrowEndsSpec.prims(ArrowEndsSpec.body("participant A\nparticipant B\nparticipant C\nA -> B : m\nref over B : r\nnote right : one\\ntwo\\nthree\\nfour\nA -> C : z"))
    lines.should contain("line 21.473,156.53 -> 84.602,156.53")
    lines.select(&.matches?(/^line 21\.473,44\.068 -> /)).should eq(["line 21.473,44.068 -> 21.473,178.774 dashed w=0.5"])
  end

  {"A -> B : m" => "activate B", "A -> B ++ : m" => "deactivate B", "A -> B : x" => "note over A : o"}.each do |message, between|
    it "draws a note past #{between.inspect} as if written under the message" do
      NoteFarSpec.svg("#{message}\n#{between}\nnote left : n").should eq(NoteFarSpec.svg("#{message}\nnote left : n\n#{between}"))
    end
  end

  {"A -> B : m\nref over B : r\nnote top : t"                                               => {"a note above or below a ref", 5},
   "A -> B : m\nref over B : r\nnote bottom : b"                                            => {"a note above or below a ref", 5},
   "alt x\nA -> B : m\nelse y\nB -> A : r\nend\nnote right : n"                             => {"a note against a group's end", 8},
   "A -> B : m\nref over B : r\nnote right : one\\ntwo\\nthree\\nfour\nnewpage\nA -> B : z" => {"a note on a ref running past a newpage", 5},
   "A -> B : m\nref over B : r\nnote right : x\\nx\\nend\nnewpage\nA -> B : z"              => {"a note on a ref running past a newpage", 5}}.each do |body, (construct, line)|
    it "refuses by name at its line: #{construct}" do
      ex = NoteFarSpec.refusal(body)
      ex.construct.should eq(construct)
      ex.line_number.should eq(line)
    end
  end

  # The refusal is for a note with a text line past the cut only. A note
  # inside its page is drawn on it (probe h09), and so is one whose folded
  # outline crosses the cut with every line above it: 1.2026.8 carries
  # nothing to the next page (support's p01; both EQ on the jar).
  {"note right : n" => ">n</text>", "note right : x\\nend" => ">end</text>"}.each do |note, text|
    it "draws #{note.inspect} on a ref before a newpage" do
      NoteFarSpec.svg("A -> B : m\nref over B : r\n#{note}\nnewpage\nA -> B : z").should contain(text)
    end
  end
end
