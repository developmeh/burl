require "./spec_helper"
require "../src/burl"
require "../src/burl/instance"

# burl-support2's read of the #416 stack (2026-11-20), the follow-up:
# a user-database lookup that raises is a site that cannot be made and is
# skipped, as ADR-0021's amendment says; a skipped site is said once on
# stderr; the lookup and the directory are remembered, but a changed
# override still moves the site; and a site emptied after it was made
# comes back.

# Runs the block with the account home looked up rather than overridden,
# through `lookup`, and the warning captured, restoring all of it after.
private def with_lookup(lookup : Proc(String?), &)
  override = Burl::Paths.account_home_override
  real = Burl::Paths.account_home_lookup
  io = Burl::Paths.account_site_warning_io
  warned = Burl::Paths.account_site_warned?
  captured = IO::Memory.new
  Burl::Paths.account_home_override = nil
  Burl::Paths.account_home_lookup = lookup
  Burl::Paths.account_site_warning_io = captured
  Burl::Paths.account_site_warned = false
  begin
    yield captured
  ensure
    Burl::Paths.account_home_lookup = real
    Burl::Paths.account_home_override = override
    Burl::Paths.account_site_warning_io = io
    Burl::Paths.account_site_warned = warned
  end
end

private def with_override(home : String, &)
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
    Burl::Paths.account_home_override = previous
    Burl::Paths.account_site_warning_io = io
    Burl::Paths.account_site_warned = warned
  end
end

private def scratch(label : String) : String
  File.tempname("lf#{label}").tap { |dir| Dir.mkdir_p(dir) }
end

private def short_notebook : String
  dir = "/tmp/lf#{Random::Secure.hex(3)}"
  Dir.mkdir_p(dir)
  path = File.join(dir, "n.burl")
  Burl::Database.create(path).close
  path
end

describe "the account lock site, after support2's read (#416 follow-up)" do
  it "skips the site when the user-database lookup raises, says so once, and a save and a listen still work" do
    with_lookup(-> { raise RuntimeError.new("getpwuid_r: Input/output error"); "".as(String?) }) do |warning|
      Burl::Paths.account_cache_dir.should be_nil
      Burl::Database.account_lock_dir.should be_nil
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Note")
        db.save
      end
      path = short_notebook
      begin
        listener = Burl::Instance.listen(path).not_nil!
        listener.paths.size.should eq(1)
        listener.close
      ensure
        FileUtils.rm_rf(File.dirname(path))
      end
      warning.to_s.lines.size.should eq(1)
      warning.to_s.should contain("the account's home could not be looked up (getpwuid_r: Input/output error)")
    end
  end

  # A failed lookup is not remembered: mostly transient, and remembered
  # it would turn the third lock off for the rest of the session.
  it "asks again after a failed lookup, so a lookup that fails once and then answers gives the next save its third lock" do
    calls = 0
    home = scratch("t")
    lookup = -> {
      calls += 1
      raise RuntimeError.new("getpwuid_r: Too many open files") if calls == 1
      home.as(String?)
    }
    with_lookup(lookup) do |warning|
      # The failure, asked for directly: opening a database can already
      # ask, so counting saves would not say which call failed.
      Burl::Paths.account_cache_dir.should be_nil
      calls.should eq(1)
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Note")
        site = File.join(home, ".cache", "burl", "locks", File.basename(Burl::Database.lock_path_for(db.path)))
        db.save
        File.exists?(site).should be_true
      end
      calls.should eq(2)
      warning.to_s.lines.size.should eq(1)
    end
  end

  # The one example that runs the real user-database lookup. The box's
  # build sandbox gives its builder a passwd entry (home /homeless-shelter),
  # so it answers there too; account_cache_dir needs a non-empty home, not
  # an existing one.
  it "finds this account's home through the real lookup, with no override" do
    real = Burl::Paths.account_home_lookup
    with_lookup(real) do
      dir = Burl::Paths.account_cache_dir.not_nil!
      {% if flag?(:darwin) %}
        dir.should end_with(File.join("Library", "Caches", "burl"))
      {% else %}
        dir.should end_with(File.join(".cache", "burl"))
      {% end %}
    end
  end

  it "looks the account's home up once, however often a save asks" do
    calls = 0
    home = scratch("h")
    with_lookup(-> { calls += 1; home.as(String?) }) do
      3.times { Burl::Paths.account_cache_dir.should eq(File.join(home, ".cache", "burl")) }
      calls.should eq(1)
    end
  end

  it "still follows a changed override, which specs move" do
    first = scratch("a")
    second = scratch("b")
    with_override(first) { Burl::Database.account_lock_dir.not_nil!.should start_with(first) }
    with_override(second) { Burl::Database.account_lock_dir.not_nil!.should start_with(second) }
  end

  it "makes the site again when it was emptied after it was made, and the save still takes its lock" do
    home = scratch("e")
    with_override(home) do |warning|
      dir = Burl::Database.account_lock_dir.not_nil!
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Note")
        FileUtils.rm_rf(dir)
        db.save
        File.exists?(Burl::Database.account_lock_path_for(db.path).not_nil!).should be_true
      end
      warning.to_s.should be_empty
    end
  end

  it "says once that a site which cannot be made is not in use" do
    blocker = File.join(scratch("f"), "file")
    File.write(blocker, "a file where a home would be")
    with_override(blocker) do |warning|
      2.times { Burl::Database.account_lock_dir.should be_nil }
      warning.to_s.lines.size.should eq(1)
      warning.to_s.should contain("could not be made")
    end
  end
end
