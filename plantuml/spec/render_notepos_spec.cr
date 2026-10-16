require "./render_notefar_spec"

# Plan 318, lane-puml-notepos: a note above or below a message (08 A13b)
# and a note on a message whose `!!` destroys a participant (A13c), both
# in T168.
describe "a note above or below a message, and a note on a !! message (08 A13b, A13c, T168)" do
  it "reads T168's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T168").map(&.name).should eq(%w(t01 t02 t03 t05 t07 t09 x01 x07 x13))
  end

  ArrowEndsSpec.transcripts("T168").each do |t|
    it "draws every primitive of #{t.name} (T168) as 1.2026.8 does, and nothing else" do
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

  it "draws a note below a message past a divider as if written under it (t22)" do
    NoteFarSpec.svg("A -> B : m\n== d ==\nnote bottom : n").should eq(NoteFarSpec.svg("A -> B : m\nnote bottom : n\n== d =="))
  end

  it "draws a note above or below an edge message beside it, away from the edge (t12)" do
    NoteFarSpec.svg("participant A\nparticipant B\nA ->] : out\nnote bottom : n").should eq(NoteFarSpec.svg("participant A\nparticipant B\nA ->] : out\nnote left : n"))
    NoteFarSpec.svg("participant A\nparticipant B\n[-> A : in\nnote top : n").should eq(NoteFarSpec.svg("participant A\nparticipant B\n[-> A : in\nnote right : n"))
  end

  {"A -> B : m\nnote top : t\nnote bottom : b"        => {"a second note against a message with a note above or below it", 5},
   "A -> B : m\nnote bottom : b\nnote left : l"       => {"a second note against a message with a note above or below it", 5},
   "A -> B : m\nnote left : l\nnote bottom : b"       => {"a second note against a message with a note above or below it", 5},
   "A -> B : m\nhnote bottom : n"                     => {"an hnote or rnote above or below a message", 4},
   "A -> B : m\nrnote top : n"                        => {"an hnote or rnote above or below a message", 4},
   "participant A\nA -> B ** : make\nnote bottom : n" => {"a note above or below a message that creates its target", 5},
   "A -> B !! : m\nnote top : n"                      => {"a note above a message whose !! destroys a participant", 4},
   "A -> B ++ : m\nnote top : n\nB --> A -- : r"      => {"a note above a message that opens or closes a bar", 4},
   "A -> B : m\nactivate B\nnote top : n"             => {"a note against a message that is not the tile just before it", 5}}.each do |body, (construct, line)|
    it "refuses by name at its line: #{construct}" do
      ex = NoteFarSpec.refusal(body)
      ex.construct.should eq(construct)
      ex.line_number.should eq(line)
    end
  end
end
