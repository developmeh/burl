require "./spec_helper"

# Plan 430, slice TRIGGER: the floor and the ceiling of a triggered recipe
# are set when burl is built (security-coordinator, note 2976). The compiler
# is run on a two-line program that says what it read, so a value that stops
# the build stops this one.
private LIMITS_SOURCE = File.expand_path("../src/burl/recipe/trigger_limits", __DIR__)

private def build_limits(floor : String? = nil, ceiling : String? = nil) : {Bool, String, String}
  # Crystal requires no absolute path, and reads a path from the file's own
  # folder only when it starts with a dot. Where the temporary folder holds
  # the source (burl-coverage) the relative path starts with a folder name.
  file = File.tempname("trigger-limits", ".cr")
  File.write(file, <<-CR)
    require #{"./#{Path[LIMITS_SOURCE].relative_to(File.dirname(file))}".inspect}
    {% puts "floor \#{Burl::Recipe::Trigger::FLOOR_SECONDS} ceiling \#{Burl::Recipe::Trigger::DAY_CEILING}" %}
    CR
  said, err = IO::Memory.new, IO::Memory.new
  status = Process.run("crystal", ["build", "--no-codegen", file],
    env: {"BURL_TRIGGER_FLOOR_SECONDS" => floor, "BURL_TRIGGER_DAY_CEILING" => ceiling},
    output: said, error: err)
  {status.success?, said.to_s, err.to_s}
ensure
  File.delete?(file) if file
end

describe "the limits of a triggered recipe" do
  it "are 60 seconds between two runs and 500 writing runs a day when nothing says else" do
    built, said, err = build_limits
    {built, err}.should eq({true, ""})
    said.lines.map(&.strip).should contain "floor 60 ceiling 500"
  end

  it "are what the build sets" do
    built, said, _ = build_limits(floor: "2", ceiling: "3")
    built.should be_true
    said.lines.map(&.strip).should contain "floor 2 ceiling 3"
  end

  {"0", "-1", "1.5", "", "off", "060", "5s"}.each do |value|
    it "stop the build with plain words for a floor of #{value.inspect}" do
      built, _, err = build_limits(floor: value)
      built.should be_false
      err.should contain "BURL_TRIGGER_FLOOR_SECONDS must be a whole number above 0, not #{value.inspect}"
    end

    it "stop the build with plain words for a ceiling of #{value.inspect}" do
      built, _, err = build_limits(ceiling: value)
      built.should be_false
      err.should contain "BURL_TRIGGER_DAY_CEILING must be a whole number above 0, not #{value.inspect}"
    end
  end
end
