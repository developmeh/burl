require "./spec_helper"

# LEAKGUARD-NONBURL (plan 285): the guard calls a descriptor a notebook by
# what the file is, not by its name. A notebook at a path with no ".burl"
# in it used to count as "elsewhere", under the slack of 8, so the suite
# stayed green with it open.
describe LeakGuard do
  it "calls a SQLite file a notebook whatever it is named" do
    with_test_dir do |dir|
      path = File.join(dir, "plain-name.sqlite")
      db = Burl::Database.create(path)
      begin
        LeakGuard.open_fds.select { |d| d.target.includes?("plain-name") }.map(&.notebook).should_not be_empty
        LeakGuard.open_fds.select { |d| d.target.includes?("plain-name") }.all?(&.notebook).should be_true
      ensure
        db.close
      end
    end
  end

  # burl-support's F1: an empty .burl, held before SQLite writes a page,
  # has no header and no sibling, and was a notebook under the name test.
  it "calls an empty file named .burl a notebook" do
    with_test_dir do |dir|
      File.open(File.join(dir, "empty.burl"), "w") do
        d = LeakGuard.open_fds.select { |x| x.target.includes?("empty.burl") }
        d.size.should eq(1) # the fixture fired
        d.first.notebook.should be_true
      end
    end
  end

  it "does not call a plain file a notebook" do
    with_test_dir do |dir|
      File.open(File.join(dir, "plain.txt"), "w") do |io|
        io.puts "not sqlite"
        d = LeakGuard.open_fds.select { |x| x.target.includes?("plain.txt") }
        d.size.should eq(1) # the fixture fired
        d.first.notebook.should be_false
      end
    end
  end

  # The probe for the guard itself: with BURL_UI_SPEC_LEAK_PROBE set, this
  # leaves a notebook open at a path with no ".burl", and the suite must
  # end red under "the ui suite leaves nothing open or behind". Unset, it
  # closes it and the suite is green.
  it "leaves a nonburl notebook open only when asked to" do
    with_test_dir do |dir|
      db = Burl::Database.create(File.join(dir, "nonburl-probe.db"))
      db.close unless ENV["BURL_UI_SPEC_LEAK_PROBE"]?
    end
  end
end
