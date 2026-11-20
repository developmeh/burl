require "./spec_helper"
require "../src/burl"

# A backend spec run must not write into the person's real cache. Every
# save locks its notebook under `Database.lock_dir`, which follows
# XDG_CACHE_HOME and falls back to ~/.cache, so a run with none set left
# one empty lock file per temporary notebook in the real ~/.cache/burl/locks
# (plan 284: 927,165 of them on 2026-11-20). spec_helper now gives a run
# a cache of its own.

private def lock_entries(dir : String) : Array(String)
  Dir.exists?(dir) ? Dir.children(dir) : [] of String
end

private def save_a_notebook : Nil
  with_test_db do |db|
    Burl::Notes.new(db.db).create(nil, "Note")
    db.save
  end
end

describe "a backend spec run's cache (plan 284)" do
  it "is a directory of the run's own, not the default under HOME" do
    cache = ENV["XDG_CACHE_HOME"]?
    cache.should_not be_nil
    Dir.exists?(cache.not_nil!).should be_true
    Burl::Database.lock_dir.should eq(File.join(cache.not_nil!, "burl", "locks"))
    Burl::Database.lock_dir.should_not start_with(File.join(Path.home.to_s, ".cache"))
  end

  it "leaves no new entry under the default ~/.cache/burl/locks when a spec saves" do
    home = File.tempname("bhm").tap { |dir| Dir.mkdir_p(dir) }
    previous = ENV["HOME"]?
    ENV["HOME"] = home
    begin
      default = File.join(home, ".cache", "burl", "locks")
      save_a_notebook
      lock_entries(default).should be_empty
      lock_entries(Burl::Database.lock_dir).should_not be_empty
    ensure
      previous ? (ENV["HOME"] = previous) : ENV.delete("HOME")
    end
  end

  # The control: the same save with XDG_CACHE_HOME unset does write under
  # HOME's ~/.cache, so the check above would see a leak if there were one.
  it "would have written there with XDG_CACHE_HOME unset" do
    home = File.tempname("bhm").tap { |dir| Dir.mkdir_p(dir) }
    previous_home = ENV["HOME"]?
    previous_cache = ENV["XDG_CACHE_HOME"]?
    ENV["HOME"] = home
    ENV.delete("XDG_CACHE_HOME")
    begin
      save_a_notebook
      lock_entries(File.join(home, ".cache", "burl", "locks")).should_not be_empty
    ensure
      previous_home ? (ENV["HOME"] = previous_home) : ENV.delete("HOME")
      previous_cache ? (ENV["XDG_CACHE_HOME"] = previous_cache) : ENV.delete("XDG_CACHE_HOME")
    end
  end
end
