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

  # These six were refused by name ("a slanted arrow with a circle, a cross,
  # a half head or an underscore") until lane-puml-slantdeco measured them:
  # T179 draws each (d01, d02, d03, d05, d06, d07).
end

# Plan 318, lane-puml-slantdeco: a slanted arrow with a decoration or half
# head at its far end (08 A5d, T179). Each end's dressing drops by its
# end's drop; a circle and a cross do not turn; `_` is stripped.
describe "a slanted arrow with a decoration or half head (08 A5d, T179)" do
  it "reads T179's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T179").map(&.name).should eq(%w(d01 d02 d03 d04 d05 d06 d07 d08 d09 d10 d11 d12 d13 d14 d15 d16 d17 d18 k01 k02 k03 k04 k05))
  end

  ArrowEndsSpec.transcripts("T179").each do |t|
    it "draws every primitive of #{t.name} (T179) as 1.2026.8 does, and nothing else" do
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
end
