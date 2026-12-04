require "./spec_helper"

# The render seeds that plant an object "this build cannot read"
# (`ui/spec/render/seed/*.sql`) spell its tag as a SQL literal, and a
# literal cannot follow a tag bump: ADR-0052 made `burl-note-v8` current
# and ADR-0056 made `-v9` and `-v10` current, and each time the seed's
# "future" tag quietly became a readable one and the read-only scenarios
# opened read-write. Two greps for tag literals missed the `.sql` files
# (burl-coordinator, 2026-11-18). This reads every seed's SQL statements,
# not its comments, so the next bump fails here by name.
#
# Predicted before the first run: two seeds plant a literal,
# read-only-footer and read-only-edit-refused, each `13:burl-note-v99,`,
# which is from the future and whose length prefix is its byte length.

private RST_SEEDS = File.join(__DIR__, "render", "seed")

private def rst_literals : Array({String, Int32, String})
  found = [] of {String, Int32, String}
  Dir.glob(File.join(RST_SEEDS, "*.sql")).sort.each do |path|
    File.read_lines(path).each do |line|
      next if line.lstrip.starts_with?("--")
      line.scan(/'(\d+):(burl-[a-z]+-v\d+),/) do |m|
        found << {File.basename(path, ".sql"), m[1].to_i, m[2]}
      end
    end
  end
  found
end

describe "the render seeds' planted object tags" do
  it "finds the seeds that plant one" do
    rst_literals.map(&.[0]).uniq.sort.should eq(["read-only-edit-refused", "read-only-footer"])
  end

  it "plants only tags this build calls from the future, with a matching length" do
    rst_literals.each do |(seed, length, tag)|
      Burl::Merkle.tag_from_the_future?(tag).should be_true, "#{seed} plants #{tag}, which this build reads"
      length.should eq(tag.bytesize)
    end
  end
end
