require "./spec_helper"

# The map file, the answers read from it, and the builder's pure parts.
# The integration spec runs the builder itself against real kcov.

private def project_at(dir : String) : Muta::Project
  Muta::Project.parse("version: 1\nroots:\n  - {name: calc, dir: calc}\n", dir)
end

# A project holding the calc fixture as its `calc` root, and a map for
# it built by hand: `combine`'s body hit by one spec.
private def with_calc_map(&)
  SpecSupport.with_fixture("calc") do |fixture|
    dir = File.join(Dir.tempdir, "muta-map-#{Random.rand(1_000_000)}")
    begin
      Dir.mkdir_p(dir)
      FileUtils.mv(fixture, File.join(dir, "calc"))
      src = File.join(dir, "calc/src/calc.cr")
      lines = Muta::Coverage::LineMap.new
      lines.add_hit("calc/src/calc.cr", 6, "calc/spec/calc_suite.cr")
      map = Muta::Coverage::Map.new("calc", 4, 1, 0,
        {"calc/src/calc.cr" => Muta::Coverage.digest(src)}, lines)
      yield project_at(dir), map, src
    ensure
      FileUtils.rm_rf(dir)
    end
  end
end

describe Muta::Coverage::Map do
  it "reads back what it writes" do
    lines = Muta::Coverage::LineMap.new
    lines.add_hit("r/src/a.cr", 3, "r/spec/b_spec.cr")
    lines.add_hit("r/src/a.cr", 3, "r/spec/a_spec.cr")
    lines.add_hit("r/src/a.cr", 9, "r/spec/a_spec.cr")
    map = Muta::Coverage::Map.new("r", 12, 2, 1, {"r/src/a.cr" => "ab" * 32}, lines)
    text = String.build { |io| map.write(io) }
    text.should start_with("# muta-cr coverage map 1\n# root\tr\n# examples\t12\n# spec-files\t2\n# failed\t1\n")
    text.should contain("r/src/a.cr\t3\tr/spec/a_spec.cr\nr/src/a.cr\t3\tr/spec/b_spec.cr\n")

    path = File.tempname("map", ".tsv")
    begin
      File.write(path, text)
      back = Muta::Coverage::Map.read(path)
      back.root_name.should eq("r")
      back.examples.should eq(12)
      back.failed.should eq(1)
      back.sources.should eq({"r/src/a.cr" => "ab" * 32})
      back.lines.classify("r/src/a.cr", 3).specs.should eq(["r/spec/a_spec.cr", "r/spec/b_spec.cr"])
      String.build { |io| back.write(io) }.should eq(text)
    ensure
      File.delete?(path)
    end
  end

  it "refuses a file that is not a map" do
    path = File.tempname("map", ".tsv")
    begin
      File.write(path, "src/a.cr\t3\tspec/a_spec.cr\n")
      expect_raises(Muta::Coverage::StaleMapError, /is not a muta-cr coverage map/) do
        Muta::Coverage::Map.read(path)
      end
    ensure
      File.delete?(path)
    end
  end
end

describe "Muta::Coverage.answer" do
  it "lists the specs for a covered line and calls an unrun line uncovered" do
    with_calc_map do |project, map, src|
      root = project.root("calc")
      covered = Muta::Coverage.answer(root, map, "calc/src/calc.cr", 6, src)
      covered.kind.covered_by?.should be_true
      covered.to_s.should eq("calc/src/calc.cr:6 is covered by 1 spec file:\n  calc/spec/calc_suite.cr\n")

      bare = Muta::Coverage.answer(root, map, "calc/src/calc.cr", 24, src)
      bare.kind.uncovered?.should be_true
      bare.to_s.should eq("calc/src/calc.cr:24 is uncovered: no calc spec runs it.\n")
    end
  end

  it "refuses a file changed since the map, a file the map lacks, and a line past the end" do
    with_calc_map do |project, map, src|
      root = project.root("calc")
      expect_raises(Muta::ConfigError, /has 26 lines, so there is no line 99/) do
        Muta::Coverage.answer(root, map, "calc/src/calc.cr", 99, src)
      end
      expect_raises(Muta::Coverage::StaleMapError, /calc\/src\/other\.cr is not in the calc map/) do
        Muta::Coverage.answer(root, map, "calc/src/other.cr", 1, src)
      end
      File.write(src, File.read(src) + "\n")
      expect_raises(Muta::Coverage::StaleMapError, /has changed since the calc map was built/) do
        Muta::Coverage.answer(root, map, "calc/src/calc.cr", 6, src)
      end
    end
  end
end

describe Muta::Coverage::Builder do
  it "reads each testcase's file and identity out of a JUnit report" do
    xml = <<-XML
      <testsuite tests="3">
        <testcase file="/r/spec/a_spec.cr" classname="r.spec.a_spec" name="adds &amp; keeps" line="4" time="0"/>
        <testcase file="/r/spec/a_spec.cr" classname="r.spec.a_spec" name="subtracts" line="8" time="0">
          <failure message="no"/>
        </testcase>
        <testcase file="/r/spec/helper.cr" classname="r.spec.helper" name="shared" line="2" time="0"/>
      </testsuite>
      XML
    groups = Muta::Coverage::Builder.testcases(xml)
    groups.keys.sort.should eq(["/r/spec/a_spec.cr", "/r/spec/helper.cr"])
    groups["/r/spec/a_spec.cr"].should contain("/r/spec/a_spec.cr:4 r.spec.a_spec adds & keeps")
    groups["/r/spec/a_spec.cr"].size.should eq(2)
    Muta::Coverage::Builder.failures(xml).should eq(1)
  end

  it "selects every line of one file with --location" do
    Muta::Coverage::Builder.location_args("/r/spec/a_spec.cr", 2)
      .should eq(["--location", "/r/spec/a_spec.cr:1", "--location", "/r/spec/a_spec.cr:2"])
  end

  it "writes an entry requiring every spec file, in byte order, relative to its own directory" do
    SpecSupport.with_fixture("calc") do |root|
      Dir.mkdir_p(File.join(root, "spec/nested"))
      File.write(File.join(root, "spec/nested/B_suite.cr"), "")
      File.write(File.join(root, "spec/a_suite.cr"), "")
      File.write(File.join(root, "spec/not_a_suite.txt"), "")
      work = File.join(root, "work")
      Dir.mkdir_p(work)
      r = Muta::Root.new(root, spec_pattern: "*_suite.cr")
      entry = Muta::Coverage::Builder.new(r, work).entry_source
      entry.lines.reject(&.starts_with?("#")).should eq([
        %(require "../spec/a_suite.cr"),
        %(require "../spec/calc_suite.cr"),
        %(require "../spec/nested/B_suite.cr"),
      ])
    end
  end

  it "names files relative to the project by way of the root, and refuses a file outside it" do
    r = Muta::Root.new("/build/source", dir: "ui")
    b = Muta::Coverage::Builder.new(r, "/tmp/w")
    b.project_path("/build/source/src/app.cr").should eq("ui/src/app.cr")
    expect_raises(Muta::Coverage::BuildError, /outside the source root/) do
      b.project_path("/home/someone/ui/src/app.cr")
    end
  end
end
