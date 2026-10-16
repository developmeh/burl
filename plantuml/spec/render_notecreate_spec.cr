require "./render_notefar_spec"

# Plan 318, lane-puml-notecreate: a note on a message that creates its
# target (08 A13e, T173).
describe "a note on a message that creates its target (08 A13e, T173)" do
  it "reads T173's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T173").map(&.name).should eq(%w(c01 c03 c05 c06 c10 c12 c14))
  end

  ArrowEndsSpec.transcripts("T173").each do |t|
    it "draws every primitive of #{t.name} (T173) as 1.2026.8 does, and nothing else" do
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

  it "starts a right note at the sender's head box when the created participant is on the left (c03)" do
    NoteFarSpec.svg("create New\nA -> New : make\nnote right : n").should match(/d="M127\.73\d*,57\.06/)
  end

  {"participant A\nA -> New ** : make\nnote top : t"     => {"a note above a message that creates its target", 5},
   "create New\nA -> New : make\nnote top : t"           => {"a note above a message that creates its target", 5},
   "participant A\nA -> New ** : make\nhnote bottom : b" => {"an hnote or rnote above or below a message", 5}}.each do |body, (construct, line)|
    it "refuses by name at its line: #{construct}" do
      ex = NoteFarSpec.refusal(body)
      ex.construct.should eq(construct)
      ex.line_number.should eq(line)
    end
  end
end
