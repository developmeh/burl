require "./spec_helper"

# The extractor's TRAP for every fixture and demo file, compared with the
# copy under spec/golden/. CODEQL_CR_RECORD=1 rewrites the copies.
# Paths are relative to the shard, as `crystal spec` runs from there, so
# the TRAP is the same in a checkout and in the nix sandbox.
describe "the extractor's TRAP" do
  inputs = Dir.glob("fixtures/**/*.cr", "demo/app/src/**/*.cr", "demo/broken/*.cr").sort

  it "has inputs to compare" do
    inputs.size.should be >= 10
  end

  inputs.each do |path|
    it "matches spec/golden/#{path}.trap" do
      work = File.tempname("codeql-cr-golden")
      begin
        CodeqlCr.extract([path], File.join(work, "archive"), File.join(work, "trap"), nil)
        got = File.read(File.join(work, "trap", path + ".trap"))
        golden = File.join("spec", "golden", path + ".trap")
        if ENV["CODEQL_CR_RECORD"]? == "1"
          Dir.mkdir_p(File.dirname(golden))
          File.write(golden, got)
        end
        CodeqlCrSpecHelper.first_difference(File.read(golden), got).should be_nil
      ensure
        FileUtils.rm_rf(work)
      end
    end
  end
end
