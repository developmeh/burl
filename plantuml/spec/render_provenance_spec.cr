require "./spec_helper"
require "./oracle_expected"

# `fixtures/render/provenance.tsv`: where each render fixture that names no
# picture-oracle version came from, and how it was judged against the
# target (plan 1354, M1c). The top-level render/*.svg carry no
# `<?plantuml?>` line, because display_list_spec.cr round-trips them
# through the shard's own writer, so nothing in them says whose drawing
# they are. render/o3 still holds 1.2026.3's drawings that were judged
# equal to the target rather than re-recorded. The guard in
# oracle_expected_diff_spec.cr lets an o3 drawing off the target's stamp
# only when it has an attested row here.
module RenderProvenanceSpec
  RENDER = OracleExpected::FIXTURES / "render"
  FILE   = RENDER / "provenance.tsv"

  ORIGINS  = {"oracle-1.2026.3", "shard"}
  STATUSES = {"attested", "moved", "shard"}
  # The ways an attested row may have been judged, as the file's header
  # describes them.
  METHODS = {"svgcmp", "svgcmp+drop_body_frames", "paint-by-value"}

  record Row, path : String, origin : String, status : String, judged : String, date : String, note : String

  def self.rows : Array(Row)
    File.read_lines(FILE).each_with_index.compact_map do |line, i|
      next if line.empty? || line.starts_with?('#')
      cols = line.split('\t')
      raise "#{FILE}:#{i + 1}: want 6 tab-separated columns, got #{cols.size}" unless cols.size == 6
      Row.new(*Tuple(String, String, String, String, String, String).from(cols))
    end.to_a
  end

  # The o3 drawings the guard lets off the target's stamp.
  def self.attested_o3 : Set(String)
    rows.select { |r| r.status == "attested" && r.path.starts_with?("o3/") }.map { |r| File.basename(r.path, ".svg") }.to_set
  end

  def self.version(svg : String) : String?
    svg[/<\?plantuml ([0-9.]+)\?>/, 1]?
  end

  # The miter join the shard writes on every polygon, as 1.2026.8 and
  # 1.2026.10 do (svg.cr's `style`), and 1.2026.3 never did.
  JAR_MITER = "stroke-linejoin:miter;stroke-miterlimit:10;"

  # Whose drawing the fixture at `path` is: the version its `<?plantuml?>`
  # line names, else its row's origin here, as `1.2026.3` or `shard`. A
  # relative `path` is under `fixtures/render`. A fixture with neither is
  # refused, so no comparison guesses.
  def self.origin(path : Path | String) : String
    path = RENDER / path unless Path[path].absolute?
    if v = version(File.read(path))
      return v
    end
    rel = Path[path].relative_to(RENDER).to_s
    row = rows.find(&.path.==(rel)) || raise "#{path}: no <?plantuml?> line and no row in #{FILE}"
    row.origin == "oracle-1.2026.3" ? "1.2026.3" : row.origin
  end

  # The shard's `svg` as it reads beside the fixture at `path`. Against
  # 1.2026.3's drawing, exactly `JAR_MITER` is cut, since 1.2026.3 wrote no
  # join; any other join or limit stays and differs. Against every other
  # origin the shard's bytes are compared whole (plan 1354, miterlimit,
  # burl-coordinator's ruling of 2026-11-17).
  def self.beside(path : Path | String, svg : String) : String
    origin(path) == "1.2026.3" ? svg.gsub(JAR_MITER, "") : svg
  end

  # The fixtures that must have a row: every top-level SVG, and every o3
  # drawing (not a baseline) that does not name the target.
  def self.unstamped : Array(String)
    top = Dir.glob((RENDER / "*.svg").to_s).map { |f| File.basename(f) }
    o3 = Dir.glob((RENDER / "o3" / "*.svg").to_s).reject(&.matches?(/\.\d+\.\d+\.\d+\.svg\z/))
      .reject { |f| version(File.read(f)) == OracleExpected::TARGET }.map { |f| "o3/#{File.basename(f)}" }
    (top + o3).sort
  end
end

describe "render/provenance.tsv" do
  rows = RenderProvenanceSpec.rows

  it "has exactly one row for every top-level render SVG and every o3 drawing not stamped with the target" do
    paths = rows.map(&.path)
    paths.tally.select { |_, n| n > 1 }.keys.should eq([] of String)
    paths.sort.should eq(RenderProvenanceSpec.unstamped)
  end

  it "names an origin, a status and a date in each row" do
    rows.each do |r|
      {r.path, RenderProvenanceSpec::ORIGINS.includes?(r.origin)}.should eq({r.path, true})
      {r.path, RenderProvenanceSpec::STATUSES.includes?(r.status)}.should eq({r.path, true})
      {r.path, r.date.matches?(/\A\d{4}-\d{2}-\d{2}\z/)}.should eq({r.path, true})
    end
  end

  # An attestation names a real method; any other row names none, and a
  # moved row says in its note what checks it now.
  it "names how each attested row was judged, and none for any other" do
    rows.each do |r|
      if r.status == "attested"
        {r.path, r.origin, RenderProvenanceSpec::METHODS.includes?(r.judged)}.should eq({r.path, "oracle-1.2026.3", true})
      else
        {r.path, r.judged}.should eq({r.path, "-"})
      end
      {r.path, r.note.strip.empty? || r.note == "-"}.should eq({r.path, false}) if r.status == "moved"
    end
  end

  it "keeps a shard row's origin the shard" do
    rows.each { |r| {r.path, r.origin == "shard"}.should eq({r.path, r.status == "shard"}) }
  end

  # An attested o3 drawing is still the one judged: 1.2026.3's, or one
  # that names no version. Re-recorded from any jar, its row must go.
  it "holds every attested o3 drawing to 1.2026.3 or to no version" do
    RenderProvenanceSpec.attested_o3.each do |name|
      v = RenderProvenanceSpec.version(File.read(RenderProvenanceSpec::RENDER / "o3" / "#{name}.svg"))
      {name, v.in?("1.2026.3", nil)}.should eq({name, true})
    end
  end

  # `plantuml-provenance-origin` (provenance-origin-check.sh) draws each
  # row's source on the 1.2026.3 jar and compares it with the fixture, so
  # every row needs one: `raster/<name>.puml`, `render/provenance-src/<name>.puml`
  # (the body the spec draws, for a fixture with neither), or the fixture's
  # own `<?plantuml-src ?>`. This runs on the laptop; the check runs on the box.
  it "has a source for every row the origin check draws" do
    rows.each do |r|
      name = File.basename(r.path, ".svg")
      has = File.exists?(RenderProvenanceSpec::RENDER.parent / "raster" / "#{name}.puml") ||
            File.exists?(RenderProvenanceSpec::RENDER / "provenance-src" / "#{name}.puml") ||
            File.read(RenderProvenanceSpec::RENDER / r.path).includes?("<?plantuml-src ")
      {r.path, has}.should eq({r.path, true})
    end
  end

  it "keeps no provenance-src file that no row names" do
    named = rows.map { |r| File.basename(r.path, ".svg") }.to_set
    Dir.glob((RenderProvenanceSpec::RENDER / "provenance-src" / "*.puml").to_s)
      .map { |f| File.basename(f, ".puml") }.reject { |n| named.includes?(n) }.should eq([] of String)
  end
end

# The shard writes the jar's miter join on every polygon, and 1.2026.3's
# drawings carry none (plan 1354, miterlimit). `beside` cuts exactly that
# join, and only against a fixture whose origin is 1.2026.3.
describe "RenderProvenanceSpec.beside" do
  pair = RenderProvenanceSpec::JAR_MITER
  svg = %(<svg><polygon points="0,0,1,1,0,1" style="stroke:#181818;stroke-width:1;#{pair}"/></svg>)

  it "cuts exactly the jar's join against a drawing of 1.2026.3's" do
    RenderProvenanceSpec.origin("align-center-lines.svg").should eq("1.2026.3")
    RenderProvenanceSpec.beside("align-center-lines.svg", svg).should eq(svg.sub(pair, ""))
  end

  it "keeps any other join or limit against a drawing of 1.2026.3's" do
    {"stroke-linejoin:round;stroke-miterlimit:10;", "stroke-linejoin:miter;stroke-miterlimit:4;"}.each do |other|
      RenderProvenanceSpec.beside("align-center-lines.svg", svg.sub(pair, other)).should eq(svg.sub(pair, other))
    end
  end

  it "keeps the join against the shard's own golden and against the target's recording" do
    RenderProvenanceSpec.origin("box-cleared-1.svg").should eq("shard")
    RenderProvenanceSpec.beside("box-cleared-1.svg", svg).should eq(svg)
    RenderProvenanceSpec.origin("o3/align-delay.svg").should eq(OracleExpected::TARGET)
    RenderProvenanceSpec.beside("o3/align-delay.svg", svg).should eq(svg)
  end

  it "refuses a fixture with no stamp and no row" do
    expect_raises(Exception, /no <\?plantuml\?> line and no row/) { RenderProvenanceSpec.beside("o3/README.md", svg) }
  end
end
