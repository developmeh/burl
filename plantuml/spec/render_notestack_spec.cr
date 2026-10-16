require "./render_notefar_spec"

# Plan 318, lane-puml-notestack: several notes on one message, one of
# them above or below it (08 A13d, T171): each note wraps the tile before
# it, in the order written.
describe "several notes on one message, one of them above or below it (08 A13d, T171)" do
  it "reads T171's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T171").map(&.name).should eq(%w(s01 s02 s05 s09 s12 s29 s49))
  end

  ArrowEndsSpec.transcripts("T171").each do |t|
    it "draws every primitive of #{t.name} (T171) as 1.2026.8 does, and nothing else" do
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

  {"A -> A : s\nnote top : t\nnote left : l"     => {"a note beside a self-message with a note above or below it", 5},
   "A -> A : s\nnote bottom : b\nnote right : r" => {"a note beside a self-message with a note above or below it", 5},
   "A <- A : s\nnote top : t\nnote right : r"    => {"a note beside a self-message with a note above or below it", 5},
   "A -> B : m\nnote left : l\nhnote top : t"    => {"an hnote or rnote above or below a message", 5}}.each do |body, (construct, line)|
    it "refuses by name at its line: #{construct}" do
      ex = NoteFarSpec.refusal(body)
      ex.construct.should eq(construct)
      ex.line_number.should eq(line)
    end
  end
end
