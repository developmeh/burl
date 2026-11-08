require "./render_arrow_ends_spec"

# Plan 318, lane-puml-slashnotes: a `/` note over two columns right of the
# note it merges with (08 T193), and a `&` member after a `/` row (08
# T195), drawn as 1.2026.8 draws them.
describe "a / note over two columns pushed right, and a & member after a / row (08 T193, T195)" do
  it "reads T193's and T195's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T193").map(&.name).should eq(%w(b01 b11 b05 q07 n377))
    ArrowEndsSpec.transcripts("T195").map(&.name).should eq(%w(a01 a05 a04 a06 a11))
  end

  {"T193", "T195"}.each do |t|
    ArrowEndsSpec.transcripts(t).each do |tr|
      it "draws every primitive of #{tr.name} (#{t}) as 1.2026.8 does, and nothing else" do
        want = tr.geometry.compact_map { |l| ArrowEndsSpec.transcript_line(l) }
        got = ArrowEndsSpec.prims(tr.source)
        left = got.dup
        want.each do |w|
          i = left.index { |g| ArrowEndsSpec.close?(g, w) }
          fail "#{tr.name}: the shard draws no #{w.inspect}; it draws #{left.inspect}" unless i
          left.delete_at(i)
        end
        left.should eq([] of String)
      end
    end
  end
end
