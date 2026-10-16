require "./render_arrow_ends_spec"

# Plan 318, lane-puml-slanted: a slanted arrow, `->(N)`, as 1.2026.8 draws
# it (08 A5d, T176). The rule is `ArrowConfiguration.getInclination1/2` and
# `ComponentRoseArrow` at 149874a: which end drops is read off the heads at
# the picture's ends, the shaft runs to the dropped end, each head is
# rotated about its tip, and the tile grows by both drops.
describe "a slanted arrow (08 A5d, T176)" do
  it "reads T176's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T176").map(&.name).should eq(%w(s02 s04 s05 s16 s19 s07 s17 s10 s11 s24 s12 s13 s15 s22 s14))
  end

  ArrowEndsSpec.transcripts("T176").each do |t|
    it "draws every primitive of #{t.name} (T176) as 1.2026.8 does, and nothing else" do
      want = t.geometry.compact_map { |l| ArrowEndsSpec.transcript_line(l) }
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

  # What A5d does not place, refused by name: a circle, a cross or a half
  # head at either end of a slanted arrow (1.2026.8 draws each, unmeasured
  # here), and the `_` the parser passes over.
  {"A x->(10) B : m", "A o->(10) B : m", "A (10)<-o B : m", "A /->(10) B : m", "A \\\\->(10) B : m", "A -_>(10) B : m"}.each do |body|
    it "refuses #{body.inspect} by name" do
      src = ArrowEndsSpec.body("participant A\nparticipant B\n#{body}")
      expect_raises(PlantUML::Render::Refused, /a slanted arrow with a circle, a cross, a half head or an underscore/) { ArrowEndsSpec.prims(src) }
    end
  end
end
