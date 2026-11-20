require "./spec_helper"
require "../src/burl"

# A flake seen once in burl-ui-render at a8dce11e (burl-coordinator,
# 2026-11-20): three scenario logs carried "the account's lock site is
# not in use: /build/.cache/burl/locks could not be made", and the #107
# gate read it. The render sandbox runs scenarios in parallel, every one
# with the sandbox's passwd home, `/build`, as its account home, so the
# first saves race to make `/build/.cache/burl/locks`. `Dir.mkdir_p`
# checks each component with `Dir.exists?` and then calls `mkdir`; a
# component another process makes in between raises EEXIST, which the
# site took for "could not be made". The env site (`Database.lock_dir`)
# had the same race and let the EEXIST escape the save.
#
# The race is staged here exactly, against the real stdlib calls: while
# armed for a path, `Dir.exists?` says it is absent, and the first
# `Dir.mkdir` of it disarms and runs the real mkdir, on a directory that
# exists by then -- "absent at every check, made by somebody else just
# before my mkdir".
module LockDirRace
  class_property armed : String? = nil
end

class Dir
  def self.exists?(path : Path | String) : Bool
    return false if LockDirRace.armed == path.to_s
    previous_def
  end

  def self.mkdir(path : Path | String, mode : Int32 = 0o777) : Nil
    LockDirRace.armed = nil if LockDirRace.armed == path.to_s
    previous_def
  end
end

# Runs the block with the account home at `home` and the warning
# captured, restoring both after, and with nothing armed at the end.
private def ldr_with_home(home : String, &)
  previous = Burl::Paths.account_home_override
  io = Burl::Paths.account_site_warning_io
  warned = Burl::Paths.account_site_warned?
  captured = IO::Memory.new
  Burl::Paths.account_home_override = home
  Burl::Paths.account_site_warning_io = captured
  Burl::Paths.account_site_warned = false
  begin
    yield captured
  ensure
    LockDirRace.armed = nil
    Burl::Paths.account_home_override = previous
    Burl::Paths.account_site_warning_io = io
    Burl::Paths.account_site_warned = warned
  end
end

describe "making a lock directory another process makes at the same moment" do
  it "takes the account site whose last directory another process made in between, and says nothing" do
    with_scratch_path("") do |home|
      ldr_with_home(home) do |warning|
        locks = File.join(home, ".cache", "burl", "locks")
        Dir.mkdir_p(locks)
        LockDirRace.armed = locks
        Burl::Database.account_lock_dir.should eq(locks)
        LockDirRace.armed.should be_nil # the race was staged: mkdir ran on it
        warning.to_s.should be_empty
      end
    end
  end

  it "takes the account site when another process made a parent in between" do
    with_scratch_path("") do |home|
      ldr_with_home(home) do |warning|
        parent = File.join(home, ".cache", "burl")
        Dir.mkdir_p(parent)
        LockDirRace.armed = parent
        Burl::Database.account_lock_dir.should eq(File.join(parent, "locks"))
        LockDirRace.armed.should be_nil
        Dir.exists?(File.join(parent, "locks")).should be_true
        warning.to_s.should be_empty
      end
    end
  end

  it "saves when another process made the environment's lock directory in between" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "Saved through the race")
      LockDirRace.armed = Burl::Database.lock_dir
      begin
        db.save
        LockDirRace.armed.should be_nil
      ensure
        LockDirRace.armed = nil
      end
    end
  end

  # The control: a component that is not a directory is still a site
  # that cannot be made, said once, and skipped.
  it "still skips, and says so, a site whose directory is a file" do
    with_scratch_path("") do |home|
      ldr_with_home(home) do |warning|
        Dir.mkdir_p(File.join(home, ".cache", "burl"))
        File.write(File.join(home, ".cache", "burl", "locks"), "")
        Burl::Database.account_lock_dir.should be_nil
        warning.to_s.should contain("could not be made")
      end
    end
  end
end

# burl-coordinator's form of the same red, with real processes: N creators
# released at once against one fresh account home, and every one must get
# the site. A real race can miss on any one run, so the staged examples
# above are the deterministic red; this is the witness that the condition
# they stage is the one parallel processes meet.
LDR_ROUNDS   =  5
LDR_CREATORS = 32

# A creator: wait for the barrier, ask for the account site, say whether
# it was got, and leave without running the suite.
if home = ENV["BURL_SPEC_LDR_HOME"]?
  barrier = ENV["BURL_SPEC_LDR_BARRIER"]
  Burl::Paths.account_home_override = home
  Burl::Paths.account_site_warning_io = IO::Memory.new
  until File.exists?(barrier)
    Fiber.yield
  end
  STDOUT.puts(Burl::Database.account_lock_dir ? "got" : "skipped")
  STDOUT.flush
  LibC._exit(0)
end

describe "N processes making one account site at once (burl-coordinator's form)" do
  it "gives the site to every one of #{LDR_CREATORS} creators, in each of #{LDR_ROUNDS} rounds" do
    answers = [] of String
    LDR_ROUNDS.times do
      with_scratch_path("") do |home|
        barrier = "#{home}.go"
        creators = Array.new(LDR_CREATORS) do
          Process.new(Process.executable_path.not_nil!,
            env: {"BURL_SPEC_LDR_HOME" => home, "BURL_SPEC_LDR_BARRIER" => barrier},
            output: Process::Redirect::Pipe, error: Process::Redirect::Inherit)
        end
        File.write(barrier, "")
        begin
          creators.each do |creator|
            answers << creator.output.gets_to_end.strip
            creator.wait
          end
        ensure
          File.delete?(barrier)
        end
      end
    end
    answers.size.should eq(LDR_ROUNDS * LDR_CREATORS)
    answers.tally.should eq({"got" => LDR_ROUNDS * LDR_CREATORS})
  end
end
