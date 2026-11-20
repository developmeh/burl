require "./spec_helper"
require "burl-backend/burl"

# A UI spec run must not write into the person's real cache. Every save
# locks its notebook under `Database.lock_dir`, which follows
# XDG_CACHE_HOME and falls back to ~/.cache, so a run with none set left
# one empty lock file per temporary notebook in the real
# ~/.cache/burl/locks (plan 284: 927,165 of them on 2026-11-20).
# ui/spec/spec_helper gives a run a cache of its own, as backend/spec's
# does.

private def lock_entries(dir : String) : Array(String)
  Dir.exists?(dir) ? Dir.children(dir) : [] of String
end

private def save_a_notebook : Nil
  with_test_db do |db|
    Burl::Notes.new(db.db).create(nil, "Note")
    db.save
  end
end

private def with_home(home : String, &)
  previous = ENV["HOME"]?
  ENV["HOME"] = home
  begin
    yield
  ensure
    previous ? (ENV["HOME"] = previous) : ENV.delete("HOME")
  end
end

describe "a UI spec run's cache (plan 284)" do
  it "is a directory of the run's own, not the default under HOME" do
    cache = ENV["XDG_CACHE_HOME"]?
    cache.should_not be_nil
    Dir.exists?(cache.not_nil!).should be_true
    Burl::Database.lock_dir.should eq(File.join(cache.not_nil!, "burl", "locks"))
    Burl::Database.lock_dir.should_not start_with(File.join(Path.home.to_s, ".cache"))
  end

  it "leaves no new entry under the default ~/.cache/burl/locks when a spec saves" do
    with_test_dir do |home|
      with_home(home) do
        save_a_notebook
        lock_entries(File.join(home, ".cache", "burl", "locks")).should be_empty
        lock_entries(Burl::Database.lock_dir).should_not be_empty
      end
    end
  end

  # The control: the same save with XDG_CACHE_HOME unset does write under
  # HOME's ~/.cache, so the check above would see a leak if there were one.
  it "would have written there with XDG_CACHE_HOME unset" do
    with_test_dir do |home|
      with_home(home) do
        previous = ENV["XDG_CACHE_HOME"]?
        ENV.delete("XDG_CACHE_HOME")
        begin
          save_a_notebook
          lock_entries(File.join(home, ".cache", "burl", "locks")).should_not be_empty
        ensure
          previous ? (ENV["XDG_CACHE_HOME"] = previous) : ENV.delete("XDG_CACHE_HOME")
        end
      end
    end
  end
end
