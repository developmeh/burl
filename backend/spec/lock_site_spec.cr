require "./spec_helper"
require "../src/burl"

# #416: the save lock lived under XDG_CACHE_HOME, which is per process,
# so a burl and a burl-mcp of one person that disagreed about it took
# two locks on one .burl and never excluded each other. The save now
# also takes the inode's lock at the account's own site, the cache
# directory under the home the user database gives the account, which
# no process environment moves.

private def with_cache_env(value : String?, &)
  previous = ENV["XDG_CACHE_HOME"]?
  value ? (ENV["XDG_CACHE_HOME"] = value) : ENV.delete("XDG_CACHE_HOME")
  begin
    yield
  ensure
    previous ? (ENV["XDG_CACHE_HOME"] = previous) : ENV.delete("XDG_CACHE_HOME")
  end
end

private def with_account_home(home : String, &)
  previous = Burl::Paths.account_home_override
  Burl::Paths.account_home_override = home
  begin
    yield
  ensure
    Burl::Paths.account_home_override = previous
  end
end

private def scratch_dir(label : String) : String
  dir = File.tempname("burl-lock-site-#{label}")
  Dir.mkdir_p(dir)
  dir
end

# Runs `db.save` in a fiber and reports whether it finished within
# `wait`. Crystal's blocking flock retries around a fiber-yielding
# sleep, so a save stuck on a lock lets this fiber run.
private def saves_within?(db : Burl::Database, wait : Time::Span) : {Bool, Exception?}
  done = false
  failure = nil.as(Exception?)
  spawn do
    begin
      db.save
      done = true
    rescue e
      failure = e
    end
  end
  (wait / 40.milliseconds).to_i.times { break if done || failure; sleep 40.milliseconds }
  {done, failure}
end

describe "the save lock's account site (#416)" do
  it "makes a save under one XDG_CACHE_HOME wait for a writer that took the lock under another" do
    home = scratch_dir("home")
    with_account_home(home) do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Note")
        # The other writer: its environment says cache A, and it holds
        # the account-site lock its own save would take.
        held = with_cache_env(scratch_dir("cache-a")) { Burl::Database.account_lock_path_for(db.path).not_nil! }
        held.should start_with(home)
        File.open(held, "a") do |holder|
          holder.flock_exclusive
          # This writer's environment says cache B, so the two locks it
          # shares with nobody under its own XDG_CACHE_HOME stop nothing.
          with_cache_env(scratch_dir("cache-b")) do
            saved = false
            failure = nil.as(Exception?)
            spawn do
              begin
                db.save
                saved = true
              rescue e
                failure = e
              end
            end
            5.times { sleep 40.milliseconds }
            failure.should be_nil
            saved.should be_false
            holder.flock_unlock
            20.times { break if saved || failure; sleep 40.milliseconds }
            raise failure.not_nil! if failure
            saved.should be_true
          end
        end
      end
    end
  end

  # #431's lock for a process with no `Database` on the file (a drain
  # copying its source) takes the same three, in `#save`'s order.
  it "makes a save under one cache wait for a drain copying the file under another" do
    home = scratch_dir("home")
    with_account_home(home) do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Note")
        acquired = Channel(Nil).new
        release = Channel(Nil).new
        copied = Channel(Nil).new
        with_cache_env(scratch_dir("drain-cache")) do
          spawn do
            Burl::Database.with_file_locked(db.path) do
              acquired.send(nil)
              release.receive
            end
            copied.send(nil)
          end
          acquired.receive
        end
        with_cache_env(scratch_dir("save-cache")) do
          saved = false
          failure = nil.as(Exception?)
          spawn do
            begin
              db.save
              saved = true
            rescue e
              failure = e
            end
          end
          5.times { sleep 40.milliseconds }
          failure.should be_nil
          saved.should be_false
          release.send(nil)
          copied.receive
          20.times { break if saved || failure; sleep 40.milliseconds }
          raise failure.not_nil! if failure
          saved.should be_true
        end
      end
    end
  end

  it "finishes a save when the environment points at the account's own site, taking that lock once" do
    home = scratch_dir("home")
    with_account_home(home) do
      # XDG_CACHE_HOME naming the same directory the account site is:
      # the second and third locks are one file, and taking it twice
      # through two descriptors would wait on itself.
      with_cache_env(File.join(home, ".cache")) do
        with_test_db do |db|
          Burl::Database.lock_path_for(db.path).should eq(Burl::Database.account_lock_path_for(db.path))
          Burl::Notes.new(db.db).create(nil, "Note")
          done, failure = saves_within?(db, 2.seconds)
          failure.should be_nil
          done.should be_true
        end
      end
    end
  end

  it "skips an account site that cannot be made, and saves as before" do
    blocker = File.tempname("burl-lock-site-file")
    File.write(blocker, "a file where a home directory would be")
    with_account_home(blocker) do
      with_test_db do |db|
        Burl::Database.account_lock_path_for(db.path).should be_nil
        Burl::Notes.new(db.db).create(nil, "Note")
        done, failure = saves_within?(db, 2.seconds)
        failure.should be_nil
        done.should be_true
      end
    end
  end

  it "computes the account's cache directory without reading XDG_CACHE_HOME or HOME" do
    with_account_home("/home/someone") do
      first = with_cache_env("/tmp/elsewhere") { Burl::Paths.account_cache_dir }
      previous_home = ENV["HOME"]?
      ENV["HOME"] = "/tmp/another-home"
      begin
        Burl::Paths.account_cache_dir.should eq(first)
      ensure
        previous_home ? (ENV["HOME"] = previous_home) : ENV.delete("HOME")
      end
      {% if flag?(:darwin) %}
        first.should eq("/home/someone/Library/Caches/burl")
      {% else %}
        first.should eq("/home/someone/.cache/burl")
      {% end %}
    end
  end
end
