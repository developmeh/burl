require "./render_arrow_ends_spec"

# Plan 318, lane-puml-hidden: `-[hidden]->` as 1.2026.8 draws it (08 A5c,
# T155): laid out as any message, nothing of it drawn, label included.
module HiddenSpec
  def self.prims(body : String) : Array(String)
    ArrowEndsSpec.prims(ArrowEndsSpec.body(body))
  end
end

describe "a hidden message (08 A5c, T155)" do
  it "reads T155's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T155").map(&.name).should eq(%w(h01 h04 h05 h06 h11 h13 h14))
  end

  ArrowEndsSpec.transcripts("T155").each do |t|
    it "draws every primitive of #{t.name} (T155) as 1.2026.8 does, and nothing else" do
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

  # Each quirk on its own.
  it "draws nothing of the hidden message, its label included, and keeps its row (h01)" do
    hidden = HiddenSpec.prims("A -[hidden]> B : hidden label\nA -> B : visible")
    hidden.none?(&.ends_with?(" hidden label")).should be_true
    hidden.find!(&.starts_with?("polygon")).should contain(",107.48,")
  end

  it "sizes the columns by its label though it is not drawn (h01 against h02)" do
    ArrowEndsSpec.svg(ArrowEndsSpec.body("A -[hidden]> B : hidden label\nA -> B : visible")).should contain(%(width="143px"))
    ArrowEndsSpec.svg(ArrowEndsSpec.body("A -[hidden]> B\nA -> B : visible")).should contain(%(width="106px"))
  end

  it "takes an autonumber: the next message is 2 (h11)" do
    HiddenSpec.prims("autonumber\nA -[hidden]> B : m\nA -> B : v").any? { |l| l.starts_with?("text") && l.ends_with?(" 2") }.should be_true
  end

  it "draws a bar it opens (h06)" do
    HiddenSpec.prims("A -[hidden]> B ++ : open\nA -> B : v\ndeactivate B").count { |l| l.starts_with?("rect") && l.includes?(" w=10 ") }.should eq(1)
  end

  it "draws a return answering it, dotted and visible (h13)" do
    p = HiddenSpec.prims("A -[hidden]> B ++ : m\nreturn r")
    p.count(&.starts_with?("polygon")).should eq(1)
    p.any? { |l| l.starts_with?("line") && l.includes?("dashed") && !l.includes?("w=0.5") }.should be_true
  end

  # The last of `dashed`, `dotted` and `hidden` in the bracket wins;
  # `bold` does not override `hidden` (burl-ff's ordering probes o1-o11
  # on the jar, 2026-10-16; `applyStyle`).
  {"A -[hidden,dashed]> B : hid"        => true,
   "A -[dashed,hidden]> B : hid"        => false,
   "A -[hidden,dotted]> B : hid"        => true,
   "A -[dashed,hidden,dotted]> B : hid" => true,
   "A -[hidden,#red,dashed]> B : hid"   => true,
   "A -[hidden,bold]> B : hid"          => false,
   "A -[bold,hidden]> B : hid"          => false}.each do |line, drawn|
    it "draws #{line.inspect} #{drawn ? "dotted, with its label" : "as nothing"}: the last line style wins" do
      p = HiddenSpec.prims("#{line}\nA -> B : after")
      p.any?(&.ends_with?(" hid")).should eq(drawn)
      p.any? { |l| l.starts_with?("line") && l.includes?(" dashed") && !l.includes?("w=0.5") }.should eq(drawn)
    end
  end
end
