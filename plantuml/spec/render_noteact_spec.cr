require "./render_notefar_spec"

module NoteActSpec
  # The left edge of the first folded note's outline: the six-point path
  # (the fold's triangle has four).
  def self.note_x(body : String) : Float64
    ArrowEndsSpec.prims(ArrowEndsSpec.body(body)).each do |p|
      if m = p.match(/\Apath M([\d.]+),[\d.]+(?: L[\d.]+,[\d.]+){5} w=0\.5\z/)
        return m[1].to_f
      end
    end
    raise "no folded note in #{body.inspect}"
  end
end

# Plan 318, lane-puml-noteact: a note right of X straight before an
# `activate X` that attaches to the message before the note (08 A12a, T187).
describe "a note right of X straight before an activate X (08 A12a, T187)" do
  it "reads T187's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T187").map(&.name).should eq(%w(a00 a04 a05 b01 c02 d03 e01 e09))
  end

  ArrowEndsSpec.transcripts("T187").each do |t|
    it "draws every primitive of #{t.name} (T187) as 1.2026.8 does, and nothing else" do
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

  # The three population sources the bug was filed on (pop25013
  # bd9bfa49/sets/bb b97, b100, b172), each with a box. The outline's left
  # edge and the canvas are 1.2026.8's.
  {"box \"b\"\nparticipant A\nend box\nactivate A\nA <- A : left\nactivate A\nA -> A : x\nnote right of A : a wider note\nactivate A"                                    => {95.0, "208"},
   "box \"b\"\nparticipant A\nend box\nA -> A ++ : long message label\nA <- A : left\nnote right of A : n\nactivate A\nA -> A ++ : m"                                    => {90.0, "232"},
   "box \"a wide box title here\"\nparticipant A\nparticipant B\nparticipant C\nend box\nA -> C : x\nactivate C\nA -> C : x\nnote right of C : a wider note\nactivate C" => {151.447, "264"}}.each do |body, (x, width)|
    it "places the note at #{x} on a #{width} wide canvas: #{body.lines.last(3).join(" / ")}" do
      NoteActSpec.note_x(body).should be_close(x, 0.0015)
      NoteFarSpec.svg(body).should contain(%(width="#{width}px"))
    end
  end

  # What the walk passes, and what it does not count: probes e03, e04, e05,
  # e22, e23 and e24 (a line that makes no event between; e04's late
  # `noteBackgroundColor` is a global `backgroundColor` here, because a
  # late note colour is refused, and the jar draws both at 72.35), e21 (a
  # `create`), e07 (a message that does not involve B, so the `activate`
  # attaches to nothing), a10 (an `activate` before any message) and e25
  # (a message between, which takes the `activate` and stops the walk),
  # each as the jar draws it.
  {"activate B\nA -> B : x\nnote right of B : a wider note\nautonumber\nactivate B"                        => 72.35,
   "activate B\nA -> B : x\nnote right of B : a wider note\nskinparam backgroundColor #eeeeee\nactivate B" => 72.35,
   "activate B\nA -> B : x\nnote right of B : a wider note\nparticipant D\nactivate B"                     => 72.35,
   "activate B\nA -> B : x\nnote right of B : a wider note\nautoactivate off\nactivate B"                  => 72.35,
   "activate B\nA -> B : x\nnote right of B : a wider note\nscale 1\nactivate B"                           => 72.35,
   "activate B\nA -> B : x\nnote right of B : a wider note\n!pragma teoz true\nactivate B"                 => 72.35,
   "activate B\nA -> B : x\nnote right of B : a wider note\ncreate C\nactivate B\nB -> C : y"              => 72.35,
   "participant C\nactivate B\nA -> C : x\nnote right of B : a wider note\nactivate B"                     => 64.496,
   "note right of B : n\nactivate B\nA -> B : x"                                                           => 62.35,
   "activate B\nA -> B : x\nnote right of B : a wider note\nA -> B : y\nactivate B"                        => 67.35}.each do |body, x|
    it "places the note at #{x}: #{body.lines.join(" / ")}" do
      NoteActSpec.note_x("participant A\nparticipant B\n#{body}").should be_close(x, 0.0015)
    end
  end

  # Every participant kind moves the note 5 for the `activate` (f01-f08,
  # g01-g08 on the jar: EQ with it).
  %w(participant actor boundary control entity database collections queue).each do |kind|
    it "moves a note right of #{kind} B 5 for an activate after it" do
      body = "participant A\n#{kind} B\nactivate B\nA -> B : x\nnote right of B : a wider note"
      (NoteActSpec.note_x("#{body}\nactivate B") - NoteActSpec.note_x(body)).should be_close(5.0, 0.0015)
    end

    it "moves a note right of #{kind} A 5 for an activate after it, on a self-message" do
      body = "#{kind} A\nactivate A\nA -> A : x\nnote right of A : a wider note"
      (NoteActSpec.note_x("#{body}\nactivate A") - NoteActSpec.note_x(body)).should be_close(5.0, 0.0015)
    end
  end

  {"A -> B : x\nnote right of B : one\n/ note right of A : two\nactivate B"                                  => 8,
   "activate B\nA -> B : x\nnote right of B : one\n/ note right of A : two\ndeactivate B"                    => 9,
   "activate B\nA -> B : x\nnote right of B : one\n/ note right of A : two\nactivate A"                      => 9,
   "activate B\nA -> B : x\nnote over A : one\n/ note over B : two\nactivate B"                              => 9,
   "activate B\nA -> B : x\nnote right of B : one\n/ note right of A : two\nnote over A : three\nactivate B" => 10,
   "participant C\nactivate A\nA -> B ++ : m\nnote over A : n\n/ note over B : n2\ndeactivate A"             => 10}.each do |body, line|
    it "refuses by name at line #{line}: #{body.lines.last(3).join(" / ")}" do
      ex = NoteFarSpec.refusal("participant A\nparticipant B\n#{body}")
      ex.construct.should eq("a lifeline command after a / note row")
      ex.line_number.should eq(line)
    end
  end

  # A message after the row takes the command itself (probe m11, EQ on
  # the jar).
  it "draws an activate after a / row when a message comes between" do
    NoteFarSpec.svg("participant A\nparticipant B\nactivate B\nA -> B : x\nnote right of B : one\n/ note right of A : two\nA -> B : y\nactivate B").should_not contain("refused")
  end

  # A deactivate after the row draws as 1.2026.8 does when its message
  # carries an activate of the same participant, or when it closes no bar
  # (burl-support's s02 and p12, probes q20 and q24, EQ on the jar). The
  # one above that is refused closes A's bar on a message whose `++` is
  # B's (q23).
  {"A -> B ++ : m\nnote over A : n\n/ note over B : n2\ndeactivate B\nA -> C : tail",
   "A -> B ++ : m\nnote over A : n\n/ note over B : n2\ndeactivate B\nA -> B : again\nA -> C : tail",
   "A -> B : m\nactivate B\nnote over A : n\n/ note over B : n2\ndeactivate B\nA -> C : tail",
   "A -> B : m\nnote over A : n\n/ note over B : n2\ndeactivate B\nA -> C : tail"}.each do |body|
    it "draws a deactivate after a / row: #{body.lines.join(" / ")}" do
      NoteFarSpec.svg("participant A\nparticipant B\nparticipant C\n#{body}").should_not contain("refused")
    end
  end

  # A destroy after a `/` row is T183's: drawn with no cross, or refused
  # under its own name at an open bar.
  it "leaves a destroy after a / row to the lifeline's rule" do
    NoteFarSpec.svg("participant A\nparticipant B\nA -> B : x\nnote right of B : one\n/ note right of A : two\ndestroy B").should_not contain("refused")
    ex = NoteFarSpec.refusal("participant A\nparticipant B\nactivate B\nA -> B : x\nnote right of B : one\n/ note right of A : two\ndestroy B")
    ex.construct.should eq("a destroy after a ref or a merged note, at an activation bar")
  end
end
