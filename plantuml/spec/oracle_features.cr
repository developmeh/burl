require "spec"
require "file_utils"
require "./gherkin/reader"
require "./gherkin/oracle_steps"
require "./gherkin/oracle_render"

# The Gherkin features in `../features/`, run against the oracle.
#
# **Not a `_spec.cr` file, on purpose.** A bare `crystal spec` -- and so
# `plantumlChecks.plantuml-spec` -- never loads it, so the parser suite stays
# free of the plantuml binary and keeps reporting the oracle scenarios
# as pending. `plantumlChecks.plantuml-oracle` runs this file alone:
#
#     crystal spec spec/oracle_features.cr
#
# with `PLANTUML` naming the pinned binary; by hand, `oracle.sh` finds
# that binary through the flake when `PLANTUML` is unset (plan 193,
# decision D).
#
# **What runs** is chosen by the `When`, not by the tag: a scenario runs
# here if one of its `When`s is an oracle `When` (README.md's four), and
# is then pending only if a step has no oracle definition or cites a
# transcript this layer cannot read -- each named as the reason. The
# tags are reported beside the counts so the two can be reconciled: an
# `@oracle` scenario whose only `When` asks for the parser or the layout
# is not this runner's, and an untagged-oracle scenario with an oracle
# `When` is.
module OracleRunner
  DIR = Path[__DIR__, "..", "features"].normalize

  def self.oracle_when(sc : Gherkin::Scenario) : String?
    sc.steps.each do |s|
      next unless s.keyword == "When"
      if mode = OracleSteps::ORACLE_WHENS[s.text]?
        return mode
      end
    end
    nil
  end

  # nil when the scenario runs, or why it is pending.
  def self.pending_reason(sc : Gherkin::Scenario) : String?
    diagram = nil.as(PlantUML::Diagram?)
    sc.steps.each do |s|
      return "no oracle step: #{s}" unless OracleSteps.defined?(s.text)
      if refs = GeometrySteps.refs_of(s.text)
        source = sc.steps.find(&.keyword.==("Given")).try(&.docstring) || ""
        diagram ||= PlantUML.parse(source)
        refs.each do |ref|
          if why = OracleGeometry.static_reason(ref, diagram)
            return why
          end
        end
      end
      if m = /\Athe oracle's output matches transcript (\d+) of (\S+\.md)\z/.match(s.text)
        begin
          if why = OracleTranscript.find(m[2], m[1].to_i).unreadable
            return why
          end
        rescue e : OracleTranscript::Unreadable
          return e.message
        end
      end
    end
    nil
  end

  # Every run a scenario's steps read, so they can be made in parallel.
  def self.requests(sc : Gherkin::Scenario, mode : String) : Array({String, String})
    source = sc.steps.find(&.keyword.==("Given")).try(&.docstring)
    return [] of {String, String} unless source
    modes = [mode]
    classic = sc.steps.any?(&.text.==(OracleSteps::CLASSIC_WHEN))
    sc.steps.each do |s|
      modes << OracleSteps.svg_mode(classic) if s.text.matches?(/\Athe oracle draws/)
      if m = /\Athe oracle's output matches transcript (\d+) of (\S+\.md)\z/.match(s.text)
        modes.concat(OracleTranscript.find(m[2], m[1].to_i).modes(mode, classic))
      end
    end
    modes.uniq.map { |md| {md, source} }
  end

  def self.run(sc : Gherkin::Scenario, path : String) : Nil
    world = OracleSteps::World.new
    sc.steps.each do |step|
      begin
        OracleSteps.run(world, step)
      rescue e : OracleSteps::Failure
        fail "#{File.basename(path)}:#{step.line}: #{step}\n  #{e.message}", path, step.line
      rescue e
        fail "#{File.basename(path)}:#{step.line}: #{step}\n  raised #{e.class}: #{e.message}", path, step.line
      end
    end
  end
end

# The binaries, settled once: `oracle.sh` resolves each through the flake
# when its variable is unset, which is a nix evaluation per call. Two of
# them: `svg` runs the picture oracle, every other mode the text-art one.
{"PLANTUML" => "which", "PLANTUML_PICTURE" => "picture-which"}.each do |var, mode|
  next if ENV[var]?
  captured = IO::Memory.new
  status = Process.run(OracleSteps::ORACLE_SH, [mode], output: captured, error: STDERR)
  abort "oracle.sh #{mode}: #{status}" unless status.success?
  ENV[var] = captured.to_s.strip
end

version = IO::Memory.new
Process.run(OracleSteps::ORACLE_SH, ["version"], output: version, error: version)
picture_version = IO::Memory.new
Process.run(OracleSteps::ORACLE_SH, ["picture-version"], output: picture_version, error: picture_version)
pinned = version.to_s.starts_with?(OracleSteps::ORACLE_VERSION) &&
         picture_version.to_s.starts_with?(OracleSteps::ORACLE_PICTURE_VERSION)

selected = [] of {Gherkin::Scenario, String, String}
census = Hash(String, Int32).new(0)
pending_reasons = Hash(String, Int32).new(0)
filter = ENV["ORACLE_FILTER"]? || ""
Dir.glob((OracleRunner::DIR / "*.feature").to_s).sort.each do |path|
  next unless File.basename(path).includes?(filter)
  Gherkin.read_file(path).scenarios.each do |sc|
    mode = OracleRunner.oracle_when(sc)
    tags = sc.tags.select(&.in?("parser", "renderer", "oracle", "unmeasured")).sort.map { |t| "@#{t}" }.join(' ')
    census["#{mode ? "oracle When" : "no oracle When"}, tagged #{tags.empty? ? "(none of the four)" : tags}"] += 1
    selected << {sc, path, mode} if mode
  end
end

requests = [] of {String, String}
selected.each do |sc, _, mode|
  next if OracleRunner.pending_reason(sc)
  requests.concat(OracleRunner.requests(sc, mode))
end
OracleRender::CORPUS.each { |body| requests << {"svg", OracleRender.source(body)} }
started = Time.instant
# Each run is a fresh JVM, and a JVM keeps about two threads runnable (JIT
# and GC beside the main one), so N workers add about 2N to load average
# (Paul, 2026-10-11: "we have to be careful with concurrent java its very
# heavy"). Measured on 14 cores the same day, 840 runs, this phase's own
# runnable threads mean/p95 against its wall time: 8 workers 17.9/24 in
# 464-568 s, 4 workers 9.4/13 in 508 s, 2 workers 4.5/8 in 952 s. Four
# halves the load at a cost inside the run-to-run noise; two doubles the
# time. ORACLE_WORKERS overrides it.
workers = (ENV["ORACLE_WORKERS"]? || System.cpu_count.clamp(1, 4).to_s).to_i
OracleSteps.prefetch(requests, workers) if pinned

puts "oracle: #{version.to_s.lines.first?} (PLANTUML=#{ENV["PLANTUML"]})"
puts "oracle, pictures: #{picture_version.to_s.lines.first?} (PLANTUML_PICTURE=#{ENV["PLANTUML_PICTURE"]})"
puts "oracle: #{requests.uniq.size} runs in #{(Time.instant - started).total_seconds.round(1)} s, #{workers} at a time"
census.to_a.sort.each { |k, v| puts "oracle census: #{v} #{k}" }

describe "oracle features" do
  it "runs the pinned oracle, #{OracleSteps::ORACLE_VERSION}" do
    version.to_s.should start_with(OracleSteps::ORACLE_VERSION)
  end

  it "runs the pinned picture oracle, #{OracleSteps::ORACLE_PICTURE_VERSION}" do
    picture_version.to_s.should start_with(OracleSteps::ORACLE_PICTURE_VERSION)
  end

  # The jar a listed live example's first pass runs (`OracleExpected.check`)
  # is the version the pin names before the target, and no other: a stale
  # PLANTUML_PICTURE_BEFORE would measure that pass against whatever it is
  # (burl-support, 2026-11-17). The space after the version keeps 1.2026.1
  # from passing for 1.2026.10.
  if before = OracleExpected::BEFORE
    it "runs the picture oracle before the target, #{before}, for the expected-DIFF list" do
      jar = ENV["PLANTUML_PICTURE_BEFORE"]? || fail "PLANTUML_PICTURE_BEFORE is unset, so no listed live example can run its first pass"
      said = IO::Memory.new
      Process.run(jar, ["-version"], output: said, error: said)
      said.to_s.should contain("PlantUML version #{before} ")
    end
  end

  # The picture oracle's own verdict on each `&` run probe
  # (`fixtures/amp-note-loop/`; plan 1354, M9): it stops with `Infinite
  # Loop?` on every probe `render/amp_note_loop.cr` refuses (`crash-*`),
  # and draws every one it lets through (`draw-*`). A `maybe-*` probe is
  # drawn by ruling whatever the jar does, so it is not held here. These
  # hold of 1.2026.9 and 1.2026.10, not of 1.2026.8, which draws them all:
  # the refusal lands with a move to a jar that loops.
  Dir.glob(Path[__DIR__, "fixtures", "amp-note-loop", "*.puml"].to_s).sort.each do |f|
    name = File.basename(f, ".puml")
    next if name.starts_with?("maybe-")
    crash = name.starts_with?("crash-")
    it "#{crash ? "stops on" : "draws"} #{name}, as the shard's & run refusal says (M9)" do
      looped = OracleSteps.run("svg", File.read(f)).stdout.includes?("Infinite Loop?")
      if crash && !looped
        fail "the picture oracle draws #{name}: it no longer loops on this & run, so the refusal in render/amp_note_loop.cr can come off (plan 1354, M9)"
      elsif !crash && looped
        fail "the picture oracle loops on #{name}, which the shard draws: widen render/amp_note_loop.cr's predicate (plan 1354, M9)"
      end
    end
  end

  selected.each do |sc, path, _|
    title = "#{File.basename(path)}: #{sc.title}"
    if reason = OracleRunner.pending_reason(sc)
      pending_reasons[reason.sub(/\A(no oracle step: \S+ \S+ \S+ \S+).*/, "\\1 ...")] += 1
      pending "#{title} (#{reason})", file: path, line: sc.line, tags: sc.tags do
      end
    else
      it title, file: path, line: sc.line, tags: sc.tags do
        OracleExpected.check("#{File.basename(path)}:#{sc.line}") { OracleRunner.run(sc, path) }
      end
    end
  end

  pending_reasons.to_a.sort_by { |k, v| {-v, k} }.each { |k, v| puts "oracle pending: #{v} #{k}" }

  # Every line of README.md's *Then, for the oracle* has a definition,
  # and every oracle `When` does: the vocabulary this layer owns is
  # whole, so a scenario is pending only for a step it does not own.
  it "defines every oracle step in README.md" do
    section = ""
    fenced = false
    missing = [] of String
    File.read_lines(OracleRunner::DIR / "README.md").each do |line|
      if line.starts_with?("```")
        fenced = !fenced
        next
      end
      if !fenced && (m = /\A###\s+(.*)\z/.match(line))
        section = m[1]
        next
      end
      next unless fenced && section.starts_with?("Then, for the oracle") && line.starts_with?("Then ")
      text = line.sub(/\s+#.*\z/, "").rstrip.lchop("Then ")
      example = text.gsub(/<n>|<NN-area\.md>/) { |p| p == "<n>" ? "1" : "01-x.md" }
        .gsub(/<[^>]*>/, "A").gsub(", ...", "")
      missing << line unless OracleSteps.defined?(example)
    end
    OracleSteps::ORACLE_WHENS.each_key { |w| missing << "When #{w}" unless OracleSteps.defined?(w) }
    missing.should eq([] of String)
  end

  # `is not drawn` passes whenever the rule for its ref finds nothing, so
  # it says nothing unless the same rule is seen finding that kind of ref
  # elsewhere. Every running scenario that asserts a ref is not drawn has
  # a running sibling asserting something of a drawn ref of the same kind
  # (burl-ff, 2026-10-04).
  it "every `is not drawn` has a running sibling that finds that kind drawn" do
    found = Hash(String, Bool).new
    absent = [] of {String, String}
    selected.each do |sc, path, _|
      next if OracleRunner.pending_reason(sc)
      sc.steps.each do |s|
        next unless refs = GeometrySteps.refs_of(s.text)
        refs.each do |ref|
          kind = GeometrySteps.chain(ref).last.kind
          if s.text.ends_with?(" is not drawn")
            absent << {kind, "#{File.basename(path)}:#{s.line}"}
          else
            found[kind] = true
          end
        end
      end
    end
    absent.reject { |kind, _| found[kind]? }.should eq([] of {String, String})
  end

  # A teoz `&` pair shares one leg y, and a return is drawn though it is
  # not a message. With both, counting messages alone balances 2 against
  # 2 and hands message 2 the return's arrow. The rule must refuse
  # instead (burl-ff's F1 diagram).
  # Plan 318, decision F ("Both"), the oracle's half: every @oracle
  # geometry scenario whose source the shard lays out holds of the
  # shard's own SVG, read through the same `OracleGeometry` the oracle's
  # SVG is read through. A scenario slice 1 refuses is not listed.
  selected.each do |sc, path, mode|
    next unless mode == "svg" && OracleRunner.pending_reason(sc).nil?
    next unless sc.steps.any? { |s| GeometrySteps.refs_of(s.text) }
    source = sc.steps.find(&.keyword.==("Given")).try(&.docstring) || next
    next unless OracleRender.lays_out?(source)
    it "#{File.basename(path)}: #{sc.title} -- holds of the shard's SVG (F1)", file: path, line: sc.line do
      OracleRender.run_on_shard(sc, source)
    end
  end

  # And shape for shape: on each source of the corpus the shard's SVG and
  # the oracle's, read through the same `OracleGeometry`, agree to three
  # decimals (decision G) on every lifeline, head, footbox and arrow, the
  # label lines, the canvas and its edges.
  OracleRender::CORPUS.each do |body|
    it "draws #{body.inspect} as the oracle does (F1)" do
      OracleExpected.check("F1 #{body.inspect}") { OracleRender.compare(OracleRender.source(body)) }
    end
  end

  # burl-ff's F1 case, once refused: the `&` pair's two arrows share a leg
  # y, and grouping by y alone handed message 2 the return's arrow. The
  # reader now splits a `&` row member by member (`OracleGeometry#
  # messages`), so message 2 is C -> D, on message 1's y, and not `r`.
  # An arrow end's `x` or `o` is drawn among its message's shapes and ends
  # nothing (OracleGeometry#decoration?, lane-puml-arrowgroup, 2026-10-16).
  # The shard draws these as 1.2026.8 does, so its SVG is read: one
  # decorated message is one arrow, and the next message is still a second.
  # A `newpage` diagram is judged page by page, each page with its own
  # messages (`OracleRender.compare_page`, lane-puml-f1pages, 2026-10-16).
  # On the shard's own pages: each matches itself, page 2's arrow's far end
  # (the shaft's x2; its start is under the head, which no ref reads) moved 0.6
  # differs on page 2 (naming message 2, its own), and page 1 is untouched.
  it "judges a newpage diagram page by page, each page with its own messages" do
    src = "@startuml\n!pragma teoz true\nA -> B : m\nnewpage\nB -> A : n\n@enduml"
    d = PlantUML.parse(src)
    pages = PlantUML::Render::Svg.render_pages(d)
    pages.size.should eq(2)
    OracleRender.compare_page(pages[0], pages[0], d, 0)
    OracleRender.compare_page(pages[1], pages[1], d, 1)
    OracleGeometry.new(OracleSvg.parse(pages[1]), d, page: 1).message_numbers.should eq([2])
    shifted = pages[1].sub(/(<line [^>]*stroke-width:1;[^>]*x2=")([\d.]+)"/) { "#{$1}#{($2.to_f + 0.6).round(4)}\"" }
    shifted.should_not eq(pages[1])
    e = expect_raises(OracleSteps::Failure) { OracleRender.compare_page(pages[1], shifted, d, 1) }
    e.message.not_nil!.should contain("message 2")
    OracleRender.compare_page(pages[0], pages[0], d, 0)
  end

  # Paged or not is the parse's call, not the shard's page count (burl-ff,
  # 2026-10-16): a shard that drops a trailing empty page draws one page,
  # took the one-page path and passed. With page 2 dropped it now fails on
  # the count; with both pages it passes.
  it "fails a shard that draws fewer pages than the oracle, down to one" do
    src = "@startuml\n!pragma teoz true\nA -> B : one\nnewpage\n@enduml"
    d = PlantUML.parse(src)
    shard = PlantUML::Render::Svg.render_pages(d)
    shard.size.should eq(2)
    OracleRender.compare_pages(src, d, shard)
    e = expect_raises(OracleSteps::Failure) { OracleRender.compare_pages(src, d, shard[0, 1]) }
    e.message.not_nil!.should contain("the pages: the oracle draws 2, the shard 1")
  end

  # Every activation bar is compared, primitive by primitive at CLOSE
  # (`OracleRender.activation_bars`, lane-puml-f1bars, 2026-10-16): no ref
  # read a bar, so a bar of any wrong height passed (burl-3a's k01m, r2 and
  # d1, wrong pictures on master, read EQ). On the shard's own SVG, with a
  # nested bar, a bar a delay cuts into two pieces and a bar open to the end:
  # it matches itself; each bar primitive moved 0.6 down (its y) or made 0.6
  # taller (a rect's height, a piece edge's y2), each one dropped, and one
  # more bar all fail: in "the activation bars", unless the change takes a
  # bar primitive across or below a band edge, which a band names first.
  it "compares every activation bar, primitive by primitive" do
    src = "@startuml\n!pragma teoz true\nparticipant A\nparticipant B\nactivate A\nA -> B ++ : x\nB -> B ++ : n\n" \
          "deactivate B\n...\nB -> A -- : y\nA -> B ++ : z\n@enduml"
    d = PlantUML.parse(src)
    svg = OracleRender.shard_svg(src)
    OracleRender.compare_page(svg, svg, d, nil)
    fm = PlantUML::Render::TableMeasure.default
    bars = OracleRender.activation_bars(svg, fm)
    bars.count(&.key.starts_with?("rect")).should be >= 5
    bars.count(&.key.starts_with?("line")).should be > 0
    groups = svg.scan(/<g><title\/>.*?<\/g>/).map(&.[0])
    groups.size.should eq(bars.count(&.key.starts_with?("rect")))
    hits, only = 0, 0
    groups.each do |g|
      g.scan(/<(?:rect|line) [^>]*>/).map(&.[0]).each do |tag|
        down = tag.sub(/( y1?=")([\d.]+)/) { "#{$1}#{($2.to_f + 0.6).round(4)}" }
        taller = tag.sub(/( (?:height|y2)=")([\d.]+)/) { "#{$1}#{($2.to_f + 0.6).round(4)}" }
        {down, taller}.each do |moved|
          moved.should_not eq(tag)
          e = expect_raises(OracleSteps::Failure) { OracleRender.compare_page(svg, svg.sub(tag, moved), d, nil) }
          hits += 1
          only += 1 if e.message.not_nil!.includes?("the activation bars")
        end
      end
      e = expect_raises(OracleSteps::Failure) { OracleRender.compare_page(svg, svg.sub(g, ""), d, nil) }
      only += 1 if e.message.not_nil!.includes?("the activation bars")
    end
    hits.should eq(2 * bars.size)
    only.should be > 0
    extra = groups.last.gsub(/( y1?=")([\d.]+)/) { "#{$1}#{($2.to_f + 40).round(4)}" }
    expect_raises(OracleSteps::Failure) { OracleRender.compare_page(svg, svg.sub(groups.last, groups.last + extra), d, nil) }
  end

  # A page break's lines are compared, one set per page at CLOSE
  # (`OracleRender.separators`, lane-puml-f1sep, 2026-10-16): read by no ref,
  # they passed moved 5 (burl-ff). Three pages draw 1, 2 and 1 of them, as
  # 1.2026.8 does. On the shard's own pages, each matches itself. Each line
  # moved 0.6 down, each one dropped, and a line added at the foot of the
  # last page all fail in "the page-break lines". Against the oracle, a
  # moved line on page 2 fails naming page 2.
  it "compares a page break's lines, page by page" do
    src = "@startuml\n!pragma teoz true\nA -> B : one\nnewpage\nB -> A : two\nnewpage\nA -> B : three\n@enduml"
    d = PlantUML.parse(src)
    pages = PlantUML::Render::Svg.render_pages(d)
    re = /<line [^>]*stroke-width:0.5;stroke-dasharray:2,2;[^>]*>/
    pages.map { |p| p.scan(re).size }.should eq([1, 2, 1])
    OracleRender.compare_pages(src, d, pages)
    pages.each_with_index do |p, i|
      OracleRender.compare_page(p, p, d, i)
      p.scan(re).map(&.[0]).each do |tag|
        down = tag.gsub(/(y[12]=")([\d.]+)/) { "#{$1}#{($2.to_f + 0.6).round(4)}" }
        {p.sub(tag, down), p.sub(tag, "")}.each do |broken|
          broken.should_not eq(p)
          expect_raises(OracleSteps::Failure, /the page-break lines/) { OracleRender.compare_page(p, broken, d, i) }
        end
      end
    end
    last = pages[2]
    extra = last.scan(re)[0][0].gsub(/(y[12]=")([\d.]+)/) { "#{$1}#{($2.to_f + 40).round(4)}" }
    expect_raises(OracleSteps::Failure, /the page-break lines/) { OracleRender.compare_page(last, last.sub("</svg>", "#{extra}</svg>"), d, 2) }
    tag = pages[1].scan(re)[1][0]
    moved = pages.dup
    moved[1] = pages[1].sub(tag, tag.gsub(/(y[12]=")([\d.]+)/) { "#{$1}#{($2.to_f + 0.6).round(4)}" })
    e = expect_raises(OracleSteps::Failure) { OracleRender.compare_pages(src, d, moved) }
    e.message.not_nil!.should contain("page 2 of 3: the page-break lines")
  end

  # An arrow in its own colour is read (`OracleGeometry#arrow_colours`,
  # lane-puml-f1paint, 2026-10-16): before, it grouped into nothing and F1
  # refused the page (corpus c0229 and 11 more). On the shard's SVG, each
  # coloured arrow is message 1 and matches itself, and every shape of it
  # moved 0.6 fails naming message 1 (or, parted from its arrow, in the
  # reader).
  it "reads an arrow in its own colour, and fails on any of its shapes moved" do
    {"A -[#red]> B", "B -[#red]> A", "A -[#red]-> B", "A -[#red,dashed]> B", "A -[#red]x B",
     "A o-[#blue]>> B", "A <-[#red]- B", "A -[#red]> A", "[-[#red]-> A"}.each do |body|
      src = "@startuml\n!pragma teoz true\nparticipant A\nparticipant B\n#{body} : m\n@enduml"
      d = PlantUML.parse(src)
      svg = OracleRender.shard_svg(src)
      svg.should_not contain("#181818;stroke-width:1;\" x1") # drawn in its colour, not the skin's
      OracleRender.compare_page(svg, svg, d, nil)
      g = OracleGeometry.new(OracleSvg.parse(svg), d)
      fm = PlantUML::Render::TableMeasure.default
      own = g.message(1).shapes.map { |x| OracleRender.band_prim(x, fm).to_s }
      own.should_not be_empty
      hits = 0
      svg.scan(/<(?:line|polygon) [^>]*>/).each do |m|
        tag = m[0]
        node = nil.as(OracleSvg::Node?)
        OracleSvg.parse(%(<svg xmlns="http://www.w3.org/2000/svg">#{tag}</svg>)).each_descendant { |n| node ||= n if n.name.in?("line", "polygon") }
        next unless own.includes?(OracleRender.band_prim(node.not_nil!, fm).to_s)
        hits += 1
        moved = svg.sub(tag, tag.sub(/((?:x1|points)=")([\d.]+)/) { "#{$1}#{($2.to_f + 0.6).round(4)}" })
        expect_raises(Exception, /message 1|groups the SVG's arrow shapes/) { OracleRender.compare_page(svg, moved, d, nil) }
      end
      {body, hits}.should eq({body, own.size})
    end
  end

  # A transparent shaft is no arrow stroke on either side (burl-ff's c04,
  # lane-puml-f1paint): unmutated the page matches the oracle (in CORPUS),
  # and with the shard's shaft made visible (`stroke:none` to `#181818`,
  # ff's `untrans`) it fails on message 1.
  it "fails a transparent arrow's shaft drawn visible" do
    src = OracleRender.source("participant A\nparticipant B\nA -[#transparent]> B : t\nA -> B : plain")
    d = PlantUML.parse(src)
    pages = PlantUML::Render::Svg.render_pages(d)
    pages[0].should contain(%(<line style="stroke:none;" ))
    OracleRender.compare_pages(src, d, pages)
    shown = pages[0].sub(/(<line [^>]*)stroke:none/) { "#{$1}stroke:#181818" }
    shown.should_not eq(pages[0])
    expect_raises(Exception, /message 1/) { OracleRender.compare_pages(src, d, [shown]) }
  end

  # A hidden message draws nothing and is not counted as drawn
  # (lane-puml-f1paint): the reader expected an arrow for it and refused the
  # page (c0235). The shard's SVG matches itself, with message 2 still
  # message 2; drawn a second time in the hidden row (halfway from the
  # lifelines' top to the visible arrow), standing in for a drawn hidden
  # message, the page groups one arrow more than the parse and fails.
  it "leaves a hidden message out of the count, and fails a page that draws it" do
    src = "@startuml\n!pragma teoz true\nA -[hidden]> B : h\nA -> B : visible\n@enduml"
    d = PlantUML.parse(src)
    svg = OracleRender.shard_svg(src)
    OracleRender.compare_page(svg, svg, d, nil)
    g = OracleGeometry.new(OracleSvg.parse(svg), d)
    g.hidden?(1).should be_true
    g.messages.size.should eq(1)
    g.message(2).labels.map(&.text).should eq(["visible"])
    shapes = svg.scan(/<(?:line|polygon) [^>]*>/).map(&.[0]).select { |t| t.includes?("#181818") && !t.includes?("dasharray") }
    shapes.size.should eq(2)
    top = svg.scan(/<line [^>]*stroke-dasharray:5,5;[^>]*y1="([\d.]+)"/).map(&.[1].to_f).min
    vy = shapes.first.match!(/y1="([\d.]+)"|points="[\d.]+,([\d.]+)/).captures.compact.first.to_f
    dy = (top - vy) / 2
    up = ->(v : String) { (v.to_f + dy).round(4).to_s }
    extra = shapes.map do |t|
      t.gsub(/(y[12]=")([\d.]+)/) { "#{$1}#{up.call($2)}" }
        .gsub(/points="([^"]+)"/) { "points=\"#{$1.split(',').map_with_index { |v, i| i.odd? ? up.call(v) : v }.join(',')}\"" }
    end
    drawn = svg.sub(shapes.last, shapes.last + extra.join)
    drawn.should_not eq(svg)
    expect_raises(GeometrySteps::Failure, /groups the SVG's arrow shapes into 2 and the parser has 1/) { OracleRender.compare_page(svg, drawn, d, nil) }
  end

  # Each return is compared (`OracleRender.compare_page`, lane-puml-f1return,
  # 2026-10-16): no ref named a return, so its head, shaft and box passed
  # moved 5 (burl-ff's probe: `A -> B ++` / `return r`, 2 of 4 shapes blind;
  # nested, 4 of 8). On the shard's SVG, every shape of every return moved
  # 0.6, one at a time, fails naming that return (or, parted from its arrow,
  # in the reader); the unmoved SVG matches itself.
  it "fails on any shape of a return moved" do
    {"A -> B ++ : m\nreturn r", "A ->> B ++ : m\nreturn r", "A -> B ++ : m\nB -> C ++ : n\nreturn ri\nreturn r",
     "A -> A ++ : m\nreturn r", "B -> A ++ : m\nreturn r",
     # In its own colour, and in the colour of the arrow it answers
     # (lane-puml-f1paint: unread before, the reader knew ArrowColor alone).
     "A -> B ++ : m\nreturn #red r", "A -[#blue]> B ++ : m\nreturn r"}.each do |body|
      src = "@startuml\n!pragma teoz true\nparticipant A\nparticipant B\nparticipant C\n#{body}\n@enduml"
      d = PlantUML.parse(src)
      svg = OracleRender.shard_svg(src)
      OracleRender.compare_page(svg, svg, d, nil)
      g = OracleGeometry.new(OracleSvg.parse(svg), d)
      fm = PlantUML::Render::TableMeasure.default
      ks = g.return_numbers
      ks.should_not be_empty
      own = ks.map { |k| g.return_drawn(k).shapes.map { |x| OracleRender.band_prim(x, fm).to_s } }
      hits = 0
      flat = own.flatten
      svg.scan(/<(?:line|polygon) [^>]*>/).each do |m|
        tag = m[0]
        node = nil.as(OracleSvg::Node?)
        OracleSvg.parse(%(<svg xmlns="http://www.w3.org/2000/svg">#{tag}</svg>)).each_descendant { |n| node ||= n if n.name.in?("line", "polygon") }
        next unless flat.includes?(OracleRender.band_prim(node.not_nil!, fm).to_s)
        hits += 1
        moved = svg.sub(tag, tag.sub(/((?:x1|points)=")([\d.]+)/) { "#{$1}#{($2.to_f + 0.6).round(4)}" })
        begin
          OracleGeometry.new(OracleSvg.parse(moved), d).messages
        rescue GeometrySteps::Failure
          expect_raises(GeometrySteps::Failure, /groups the SVG's arrow shapes/) { OracleRender.compare_page(svg, moved, d, nil) }
          next
        end
        expect_raises(OracleSteps::Failure, /^return \d/) { OracleRender.compare_page(svg, moved, d, nil) }
      end
      {body, hits}.should eq({body, own.sum(&.size)})
    end
  end

  # A slanted arrow is read whole (`OracleGeometry#read_messages`,
  # lane-puml-f1slant, 2026-10-16): its shaft joins the message by either end,
  # and a rotated head has its tip's y. Before, its shapes landed on two legs
  # and F1 refused the page. On the shard's SVG, each slanted body matches
  # itself, message 1 holds every head and the shaft, and the shaft's dropped
  # end moved 0.6 down, or any shape moved 0.6 right, fails naming message 1
  # (or, parted from its arrow, in the reader).
  it "reads a slanted arrow whole, and fails on any of its shapes moved" do
    {"A ->(10) B : m" => 2, "A (10)<- B : m" => 2, "A ->>(10) B : m" => 3, "A (5)<->(5) B : x" => 3, "A <->(10) B" => 3, "A (5)<->> B : m" => 4}.each do |body, n|
      src = "@startuml\n!pragma teoz true\nparticipant A\nparticipant B\n#{body}\n@enduml"
      d = PlantUML.parse(src)
      svg = OracleRender.shard_svg(src)
      OracleRender.compare_page(svg, svg, d, nil)
      g = OracleGeometry.new(OracleSvg.parse(svg), d)
      g.messages.size.should eq(1)
      g.message(1).shapes.size.should eq(n)
      tags = svg.scan(/<(?:line|polygon) [^>]*>/).map(&.[0]).reject(&.includes?("dasharray"))
      tags.size.should eq(n)
      shaft = tags.find! { |t| t.starts_with?("<line") && t[/y1="([\d.]+)"/, 1] != t[/y2="([\d.]+)"/, 1] }
      moves = tags.map { |t| {t, t.sub(/((?:x1|points)=")([\d.]+)/) { "#{$1}#{($2.to_f + 0.6).round(4)}" }} }
      moves << {shaft, shaft.sub(/( y2=")([\d.]+)/) { "#{$1}#{($2.to_f + 0.6).round(4)}" }}
      moves.each do |tag, moved|
        moved.should_not eq(tag)
        expect_raises(Exception, /message 1|groups the SVG's arrow shapes/) { OracleRender.compare_page(svg, svg.sub(tag, moved), d, nil) }
      end
    end
  end

  # Each arrow's own shapes, its head polygons and shaft lines, are compared
  # primitive by primitive at CLOSE (`OracleRender.compare_page`, lane-puml-
  # f1arrow, 2026-10-16). The arrow ref is the box round them, so a shape
  # inside the box, as a leftward shaft's start is under its head (x1 26.473
  # under a tip at 22.473), could move and every page still passed. Every head
  # family, every shape of message 1 moved 0.6 by its first number, one at a
  # time: each move must reach a shape of message 1, and each must fail. A
  # move the reader still groups fails naming message 1 (its arrow box, or a
  # shape inside it in "message 1's shapes"); one that parts a shape from its
  # arrow fails in the reader.
  it "fails on any of an arrow's own shapes moved, in every head family" do
    inside = Hash(String, Int32).new(0)
    {"B -> A", "B ->> A", "B -\\ A", "B -// A", "B <-> A", "B \\\\- A", "B --> A",
     "B ->x A", "B o-> A", "B o<->o A", "A -> A", "[-> A", "A ->]", "A -> B"}.each do |body|
      src = "@startuml\n!pragma teoz true\nparticipant A\nparticipant B\n#{body} : m\n@enduml"
      d = PlantUML.parse(src)
      svg = OracleRender.shard_svg(src)
      OracleRender.compare_page(svg, svg, d, nil)
      g = OracleGeometry.new(OracleSvg.parse(svg), d)
      fm = PlantUML::Render::TableMeasure.default
      own = g.message(1).shapes.map { |x| OracleRender.band_prim(x, fm).to_s }
      own.should_not be_empty
      hits = 0
      svg.scan(/<(?:line|polygon) [^>]*>/).each do |m|
        tag = m[0]
        moved_tag = tag.sub(/((?:x1|points)=")([\d.]+)/) { "#{$1}#{($2.to_f + 0.6).round(4)}" }
        moved = svg.sub(tag, moved_tag)
        h = OracleGeometry.new(OracleSvg.parse(moved), d)
        begin
          shapes = h.message(1).shapes.map { |x| OracleRender.band_prim(x, fm).to_s }
        rescue GeometrySteps::Failure
          hits += 1
          expect_raises(GeometrySteps::Failure, /groups the SVG's arrow shapes/) { OracleRender.compare_page(svg, moved, d, nil) }
          next
        end
        next if shapes == own
        hits += 1
        e = expect_raises(OracleSteps::Failure, /message 1/) { OracleRender.compare_page(svg, moved, d, nil) }
        inside[body] += 1 if e.message.not_nil!.includes?("message 1's shapes")
      end
      {body, hits}.should eq({body, own.size})
    end
    # Measured: each family but `->x` has a shape inside its arrow box (the
    # leftward shaft start under its head, both of a `<->`, a self-loop's
    # legs, ...), which only "message 1's shapes" sees. `->x` draws one shape,
    # its shaft, its box exactly; its `x` is a decoration, compared above.
    inside.reject("B ->x A").values.should_not contain(0)
    inside.size.should eq(13)
  end

  it "reads an x- or o-decorated arrow as one message, and the next as another" do
    {"A <-x B\nA -> B : two", "A o<->o B\nA -> B : two", "A <->x B\nA -> B : two"}.each do |body|
      src = "@startuml\n!pragma teoz true\n#{body}\n@enduml"
      g = OracleGeometry.new(OracleSvg.parse(OracleRender.shard_svg(src)), PlantUML.parse(src))
      g.messages.size.should eq(2)
      g.message(2).labels.map(&.text).should eq(["two"])
    end
  end

  # What the arrow reader passes over is kept on its message and compared
  # (burl-ff, 2026-10-16: with the x strokes or the o circles moved 5,
  # every page still passed). On the shard's SVG: an `x` moved 5 or an `o`
  # moved 5 differs in message 1's decorations, the unmoved SVG matches
  # itself, and a leading `o` (`A o-> B`) is held for its message.
  it "keeps an arrow's x and o on its message, and they differ when moved" do
    {"A ->x B : m" => /<line ([^>]*stroke-width:2;[^>]*)x1="([\d.]+)"/, "A o-> B : m" => /<ellipse ([^>]*)cx="([\d.]+)"/}.each do |body, re|
      src = "@startuml\n!pragma teoz true\n#{body}\n@enduml"
      svg = OracleRender.shard_svg(src)
      g = OracleGeometry.new(OracleSvg.parse(svg), PlantUML.parse(src))
      g.message(1).decorations.should_not be_empty
      moved = svg.sub(re) { "<#{$0.starts_with?("<line") ? "line" : "ellipse"} #{$1}#{$0.starts_with?("<line") ? "x1" : "cx"}=\"#{$2.to_f + 5}\"" }
      moved.should_not eq(svg)
      h = OracleGeometry.new(OracleSvg.parse(moved), PlantUML.parse(src))
      fm = PlantUML::Render::TableMeasure.default
      OracleRender.band_difference(g.message(1).decorations.map { |x| OracleRender.band_prim(x, fm) },
        g.message(1).decorations.map { |x| OracleRender.band_prim(x, fm) }).should be_nil
      OracleRender.band_difference(g.message(1).decorations.map { |x| OracleRender.band_prim(x, fm) },
        h.message(1).decorations.map { |x| OracleRender.band_prim(x, fm) }).should_not be_nil
    end
  end

  it "reads a `&` pair as two messages, not message 2 as the return (burl-ff F1)" do
    src = "@startuml\n!pragma teoz true\nA -> B ++ : one\n& C -> D : two\nreturn r\n@enduml"
    run = OracleSteps.run("svg", src)
    g = OracleGeometry.new(OracleSvg.parse(run.stdout), PlantUML.parse(src))
    one, two = g.arrow(1), g.arrow(2)
    # As 1.2026.8 prints them, to 3 decimals (1.2026.3 printed y 75.7739).
    {two.x!.lo, two.x!.hi, two.y!.lo}.should eq({106.678, 151.454, 75.774})
    {one.x!.lo, one.x!.hi, one.y!.lo}.should eq({21.473, 66.704, 75.774})
    g.message(2).labels.map(&.text).should eq(["two"])
  end

  # A head is compared by its printed parts, x and width, each at CLOSE
  # (`OracleRender.same?`, `:extent`). c0118's head of "Third" (02:668,
  # 2026-10-15): x 164.11, width 48.44 in 1.2026.8, x 164.1096, width
  # 48.4398 in the shard -- parts 0.0004 and 0.0002 apart, right edges
  # 0.0006 -- passes. burl-ff's cases against x 100, width 50 (re-check of
  # 32bef6b6, whose summed bound passed all four) each miss on the width
  # alone and must fail. With the width compare taken out of `same?`, all
  # four pass, so this spec goes red (checked 2026-10-15).
  it "compares a head by its printed x and width, not their sum (c0118, burl-ff's cases)" do
    box = ->(x : Float64, w : Float64) { GeometrySteps::Box.new(GeometrySteps::Span.new(x, x + w), GeometrySteps::Span.new(10.0, 43.068)) }
    rect = {:extent, :extent}
    OracleRender.same?(box.call(164.11, 48.44), box.call(164.1096, 48.4398), rect).should be_true
    oracle = box.call(100.0, 50.0)
    [{100.0, 50.001}, {100.0, 50.0006}, {99.9995, 50.0016}, {100.0005, 49.9985}].each do |x, w|
      OracleRender.same?(oracle, box.call(x, w), rect).should be_false
    end
    # By edges, a width 0.001 out passes when x leans 0.0005 the other way
    # (its far edge is then 0.0005 out); by parts it fails.
    OracleRender.same?(oracle, box.call(99.9995, 50.0010), {:edges, :edges}).should be_true
    OracleRender.same?(oracle, box.call(99.9995, 50.0010), rect).should be_false
  end

  # The band compare sees a glyph head, which `head_node` cannot (burl-ff's
  # finding, plan 318's backlog, 2026-10-15). The shard's own SVG for an
  # actor against itself: equal. Its head's ellipse moved 0.0006 right, its
  # figure's path one number 0.0006 down, or the footbox's figure dropped:
  # each a difference, in the band it belongs to. A message's arrow moved
  # 0.0006 is in neither band, so the bands alone stay equal.
  it "compares a glyph head primitive by primitive (an actor, burl-ff's finding)" do
    src = "@startuml\n!pragma teoz true\nactor Al\nparticipant B\nAl -> B : hi\n@enduml"
    svg = OracleRender.shard_svg(src)
    heads, feet, _ = OracleRender.bands(svg)
    heads.map(&.key).should contain(%(ellipse  cx,cy,rx,ry))
    feet.map(&.key).should contain(%(ellipse  cx,cy,rx,ry))
    {0, 1}.each { |i| OracleRender.band_difference(OracleRender.bands(svg)[i], OracleRender.bands(svg)[i]).should be_nil }
    shifted = svg.sub(/cx="23\.5" cy="18\.5"/, %(cx="23.5006" cy="18.5"))
    shifted.should_not eq(svg)
    OracleRender.band_difference(heads, OracleRender.bands(shifted)[0]).should_not be_nil
    bent = svg.sub("M23.5,26.5 L23.5,53.5", "M23.5,26.5 L23.5,53.5006")
    bent.should_not eq(svg)
    OracleRender.band_difference(heads, OracleRender.bands(bent)[0]).should_not be_nil
    footless = svg.sub(/<ellipse cx="23\.5" cy="166\.3418"[^>]*\/>/, "")
    footless.should_not eq(svg)
    OracleRender.band_difference(feet, OracleRender.bands(footless)[1]).should_not be_nil
    moved = svg.sub(%(x1="23.5" x2="52.888" y1="120.7739"), %(x1="23.5006" x2="52.888" y1="120.7739"))
    moved.should_not eq(svg)
    {0, 1}.each { |i| OracleRender.band_difference(OracleRender.bands(svg)[i], OracleRender.bands(moved)[i]).should be_nil }
  end

  # A created column's head is on its own lifeline, in neither row (burl-ff,
  # 2026-10-15: a created actor's ellipse moved 7 left both rows equal). Its
  # band holds the figure; that move differs there, and the unmoved SVG
  # matches itself. A box frame crosses both lifeline edges: it is in the
  # third set, and moving it differs there.
  it "compares a created glyph head in its own band, and a straddling frame in its set" do
    src = "@startuml\n!pragma teoz true\nparticipant A\nA -> B : before\ncreate actor X\nA -> X : make\nX -> A : back\n@enduml"
    svg = OracleRender.shard_svg(src)
    created = OracleRender.created_bands(svg)
    created.keys.should eq(["X"])
    created["X"].map(&.key).should contain(%(ellipse  cx,cy,rx,ry))
    OracleRender.band_difference(created["X"], OracleRender.created_bands(svg)["X"]).should be_nil
    moved = svg.sub(%(cx="120.888" cy="137.2739"), %(cx="113.888" cy="137.2739"))
    moved.should_not eq(svg)
    OracleRender.band_difference(created["X"], OracleRender.created_bands(moved)["X"]).should_not be_nil
    # burl-ff, 2026-10-16: under plain `participant` heads the top head row
    # is 33 tall, and a window cut at that height held only the figure's top.
    # Its body moved 3 down and its name moved 3 right both differ now.
    body = svg.sub("L133.888,187.2739", "L133.888,190.2739")
    body.should_not eq(svg)
    OracleRender.band_difference(created["X"], OracleRender.created_bands(body)["X"]).should_not be_nil
    name = svg.sub(%(x="113.786" y="203.7399"), %(x="116.786" y="203.7399"))
    name.should_not eq(svg)
    OracleRender.band_difference(created["X"], OracleRender.created_bands(name)["X"]).should_not be_nil
    {0, 1}.each { |i| OracleRender.band_difference(OracleRender.bands(svg)[i], OracleRender.bands(moved)[i]).should be_nil }
    boxed = OracleRender.shard_svg("@startuml\n!pragma teoz true\nbox \"bx\"\nparticipant A\nend box\nparticipant B\nA -> B : x\n@enduml")
    frames = OracleRender.bands(boxed)[2]
    frames.map(&.key).should contain(%(rect  x,y,width,height))
    shifted = boxed.sub(/(<rect fill="#DDDDDD"[^>]* x=")([\d.]+)"/) { "#{$1}#{($2.to_f + 0.0006).round(4)}\"" }
    shifted.should_not eq(boxed)
    OracleRender.band_difference(frames, OracleRender.bands(shifted)[2]).should_not be_nil
  end

  # Every geometry line of README.md's *Then, for the renderer* -- the
  # ones comparing `<ref>`s, the diagram's size, a label's line count --
  # is defined once in `geometry_steps.cr`, and so answers here.
  it "defines every geometry step in README.md" do
    section = ""
    fenced = false
    missing = [] of String
    File.read_lines(OracleRunner::DIR / "README.md").each do |line|
      if line.starts_with?("```")
        fenced = !fenced
        next
      end
      if !fenced && (m = /\A###\s+(.*)\z/.match(line))
        section = m[1]
        next
      end
      next unless fenced && section.starts_with?("Then, for the renderer") && line.starts_with?("Then ")
      text = line.sub(/\s+#.*\z/, "").rstrip.lchop("Then ")
      next unless text.includes?("<ref>") || text.starts_with?("the diagram is") || text.includes?("label is drawn on")
      example = text.gsub("<ref>", "the lifeline of \"A\"").gsub("<n>", "1").gsub("<colour>", "#000000")
      missing << line unless GeometrySteps.matching(example).size == 1
    end
    missing.should eq([] of String)
  end
end
