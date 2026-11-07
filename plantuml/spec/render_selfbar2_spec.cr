require "./render_arrow_ends_spec"

# Plan 318, lane-puml-selfbar2: a self-message at an activation bar that
# `--++` closes and reopens (08 T188), or that closes two bars at once
# (08 T189), drawn as 1.2026.8 draws it. A self-message
# that creates is refused by the parser before layout, as the jar refuses
# it, so layout has no create arm for one.
describe "a self-message that closes and reopens a bar, or closes two (08 T188, T189)" do
  it "reads T188's and T189's transcripts out of 08" do
    ArrowEndsSpec.transcripts("T188").map(&.name).should eq(%w(t188a t188b t188c t188d t188e t188f t188g t188h t188i t188j t188k))
    ArrowEndsSpec.transcripts("T189").map(&.name).should eq(%w(t189a t189b t189c t189d t189e t189f t189g t189h))
  end

  {"T188", "T189"}.each do |t|
    ArrowEndsSpec.transcripts(t).each do |tr|
      it "draws every primitive of #{tr.name} (#{t}) as 1.2026.8 does, and nothing else" do
        # 1.2026.8 draws a group's frame rect twice and the shard once, the
        # convention svg-judge's `oracle_frames.py` undoes; t188j and t188k
        # are in a group.
        want = tr.geometry.compact_map { |l| ArrowEndsSpec.transcript_line(l) }.uniq { |l| l.starts_with?("rect") ? l : l.object_id }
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

  # The two bars of a `--++`, read off burl-ff's a11f source c-mmpp-self
  # (`A -> A ++ : s` / `A -> A --++ : t` / `A -> A -- : u`), which the
  # jar draws with them: the closed bar ends at the return leg, 133.48,
  # and the opened one starts 8 below it.
  it "ends the bar `--++` closes at the return leg and starts the next 8 below (c-mmpp-self)" do
    bars = ArrowEndsSpec.prims(ArrowEndsSpec.body("A -> A ++ : s\nA -> A --++ : t\nA -> A -- : u")).select(&.matches?(/\Arect x=16\.473 /))
    bars.should eq(["rect x=16.473 y=88.774 w=10 h=44.706", "rect x=16.473 y=141.48 w=10 h=23.706"])
  end

  # These pin why layout needs no create arm for a self-message: if the
  # parser ever let one through, it would reach layout undrawn.
  {
    "create B\nB -> B : y",
    "A -> B : x\ncreate C\nC -> C : y",
    "A -> B ++ : x\ncreate B\nB -> B : y",
  }.each do |body|
    it "refuses a self-create before layout, as 1.2026.8 does: #{body.inspect}" do
      d = PlantUML.parse("@startuml\n#{body}\n@enduml")
      d.unsupported.map(&.construct).should eq ["create"]
    end
  end
end
