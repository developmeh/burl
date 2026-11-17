require "./spec_helper"
require "./oracle_expected"

# The expected-DIFF list itself (plan 1354, M1; `oracle_expected.cr` runs
# its examples). A move of the picture oracle fills it, by cause, and each
# re-earn slice deletes its own cause's lines; nothing else adds one.
module OracleExpectedDiffSpec
  # Each cause's keys when the move that filled the list landed. A cause
  # may fall below its ceiling and never rise above it, so the list cannot
  # grow without this changing in review. Set by the move to 1.2026.10
  # (plan 1354, M1, 2026-11-17).
  CEILING = {
    "group-margin"            => 32,
    "padding-banner"          => 22,
    "c4-property-table"       => 11,
    "later-stereotype-wins"   => 7,
    "nbsp-trim"               => 5,
    "m11-cluster-title-words" => 14,
    "m12-cluster-title-wrap"  => 12,
    "m3-minclass"             => 19,
  }

  # The directories the picture oracle's recordings live in.
  RECORDINGS = {"render/oracle", "render/o3", "description", "state", "pages"}

  # render/o3's drawings still held to 1.2026.3: 22 stamped 1.2026.3,
  # which the shard follows and 1.2026.8 already drew differently (ruling
  # I: actor styles, group fonts, mono colours, scale), and 16 that carry
  # no version at all. They are unjudged against the target, and M1c (plan
  # 1354) owns them; a name leaves this list when M1c re-records it.
  HELD = %w(
    actor-awesome-colour actor-awesome-dashed actor-awesome-nofoot actor-hollow-colour
    actor-hollow-nofoot actor-hollow-reverse align-group colour-group-else
    colour-kinds colour-mono colour-mono-kinds colour-reverse
    colour-reverse-all font-arrow font-arrow-then-default font-default
    font-default-box font-default-last font-default-legend font-kind-last
    font-participant fs-group-30 fs-group-label-12 fs-group-label-20
    reader-delay-thin-arrow scale-2 scale-250-height scale-300-width
    scale-300x200 scale-7-3 scale-dpi-150 scale-dpi-200-scale-1.3
    scale-half scale-max-120-width scale-plain style-strictuml
    text-align-legend text-align-messages
  )

  # The oracle's answers that carry no `<?plantuml?>` line of their own: the
  # `.dot` text it hands Graphviz (description, state) and its verdict on
  # each corpus diagram (corpus/manifest.tsv). Each directory's
  # `oracle.version` names the version they were recorded from, by hand,
  # since nothing in them can (burl-support, 2026-11-17). A move re-records
  # them, or re-measures them unchanged, and then sets it.
  STAMPED = {"description", "state", "corpus"}

  # A recording kept for the version before the target:
  # `<name>.<version>.svg`, or `.dot` for the text a description page hands
  # Graphviz.
  BASELINE = /\.\d+\.\d+\.\d+\.(svg|dot)\z/

  def self.fixture_keys : Array(String)
    OracleExpected::ENTRIES.keys.reject { |k| k.includes?(':') || k.starts_with?("F1 ") }
  end

  def self.version(svg : String) : String?
    svg[/<\?plantuml ([0-9.]+)\?>/, 1]?
  end
end

describe "the expected-DIFF list for a move of the picture oracle" do
  it "holds no cause above its ceiling, and no cause without one" do
    tally = OracleExpected::ENTRIES.values.map(&.first.cause).tally
    tally.each do |cause, n|
      ceiling = OracleExpectedDiffSpec::CEILING[cause]?
      fail "#{cause}: no ceiling; the list only shrinks" unless ceiling
      fail "#{cause}: #{n} keys, above its ceiling of #{ceiling}" if n > ceiling
    end
  end

  # A file that runs no `check` cannot report a listed key no example ran,
  # so each named file must call it.
  it "names spec files that exist and run its examples through check" do
    OracleExpected::ENTRIES.values.flatten.map(&.file).uniq.each do |f|
      path = Path[__DIR__, f]
      {f, File.exists?(path) && File.read(path).includes?("OracleExpected.check")}.should eq({f, true})
    end
  end

  # A `.dot` names no version, so only that its baseline is there is held
  # here; its directory's `oracle.version` stamps the rest.
  it "keeps the version before the target's recording beside each listed fixture" do
    OracleExpectedDiffSpec.fixture_keys.each do |k|
      path = OracleExpected::FIXTURES / k
      before = OracleExpected.baseline(path)
      {k, File.exists?(before)}.should eq({k, true})
      next if k.ends_with?(".dot")
      {k, OracleExpectedDiffSpec.version(File.read(path))}.should eq({k, OracleExpected::TARGET})
      {k, OracleExpectedDiffSpec.version(File.read(before))}.should eq({k, OracleExpected::BEFORE})
    end
  end

  it "keeps no baseline the list does not name" do
    listed = OracleExpectedDiffSpec.fixture_keys.map { |k| OracleExpected.baseline(OracleExpected::FIXTURES / k).to_s }.to_set
    Dir.glob((OracleExpected::FIXTURES / "**" / "*.{svg,dot}").to_s).each do |f|
      next unless f.matches?(OracleExpectedDiffSpec::BASELINE)
      {f, listed.includes?(f)}.should eq({f, true})
    end
  end

  # The folder names no version, so each recording names its own, and it
  # is the target `picture-oracle.pin` names.
  it "finds every other recording drawn by the target" do
    n = 0
    OracleExpectedDiffSpec::RECORDINGS.each do |dir|
      Dir.glob((OracleExpected::FIXTURES / dir / "*.svg").to_s).each do |f|
        next if f.matches?(OracleExpectedDiffSpec::BASELINE)
        next if dir == "render/o3" && OracleExpectedDiffSpec::HELD.includes?(File.basename(f, ".svg"))
        {f, OracleExpectedDiffSpec.version(File.read(f))}.should eq({f, OracleExpected::TARGET})
        n += 1
      end
    end
    n.should be > 1500
  end

  # A held drawing is still 1.2026.3's, or carries no version at all: one
  # re-recorded from any other jar comes off the list (burl-support,
  # 2026-11-17).
  it "holds back only 1.2026.3's drawings and unversioned ones" do
    OracleExpectedDiffSpec::HELD.each do |name|
      path = OracleExpected::FIXTURES / "render" / "o3" / "#{name}.svg"
      {name, File.exists?(path) && OracleExpectedDiffSpec.version(File.read(path)).in?("1.2026.3", nil)}.should eq({name, true})
    end
  end

  it "finds the oracle's unversioned answers stamped with the target" do
    OracleExpectedDiffSpec::STAMPED.each do |dir|
      stamp = OracleExpected::FIXTURES / dir / "oracle.version"
      {dir, File.read(stamp).strip}.should eq({dir, OracleExpected::TARGET})
    end
  end
end
