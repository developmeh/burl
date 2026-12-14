require "./spec_helper"
require "../src/burl/instance"

# Plan 284 (#416's flaw, in the handoff socket): a burl's socket lived
# only under XDG_CACHE_HOME, which is per process, so a second burl
# whose environment named another cache looked in another directory,
# found nobody, and opened a second window on a notebook already open.
# The socket now also lives at the account's site, which every process
# of the account computes alike (spec_helper gives each run its own).

private def with_cache_env(value : String, &)
  previous = ENV["XDG_CACHE_HOME"]?
  ENV["XDG_CACHE_HOME"] = value
  begin
    yield
  ensure
    previous ? (ENV["XDG_CACHE_HOME"] = previous) : ENV.delete("XDG_CACHE_HOME")
  end
end

# Short on purpose: a socket path is capped at 107 bytes.
private def short_dir : String
  dir = "/tmp/bs#{Random::Secure.hex(3)}"
  Dir.mkdir_p(dir)
  dir
end

private def with_notebook(&)
  path = File.join(short_dir, "n.burl")
  Burl::Database.create(path).close
  yield path
end

describe "the handoff socket's account site (plan 284, #416's flaw)" do
  # spec_helper's account home sits under TMPDIR. Under a long one, such
  # as the desk's /home/samuraipanzer/m3/tmp, the account's socket came
  # to 109 bytes, and `Instance.socket_paths_for` drops a site over
  # `SOCKET_PATH_MAX` without a word (plan 281, SOCKETPATHTMPDIR). So
  # these examples get a short home of their own.
  around_each do |example|
    home = short_dir
    previous = Burl::Paths.account_home_override
    Burl::Paths.account_home_override = home
    begin
      example.run
    ensure
      Burl::Paths.account_home_override = previous
      FileUtils.rm_rf(home)
    end
  end

  it "is found by a burl whose XDG_CACHE_HOME names another cache, which then hands off" do
    with_notebook do |path|
      with_cache_env(short_dir) do
        name = File.basename(Burl::Instance.socket_path_for(path))
        sites = Burl::Instance.socket_dirs.map { |dir| File.join(dir, name) }
        Burl::Instance.socket_paths_for(path).should eq(sites),
          "a site was left out for a socket path over #{Burl::Instance::SOCKET_PATH_MAX} bytes: #{sites}"
      end
      listener = with_cache_env(short_dir) { Burl::Instance.listen(path).not_nil! }
      begin
        with_cache_env(short_dir) do
          Burl::Instance.holder?(path).should be_true
          Burl::Instance.deliver(path, "open #{path}").should be_true
          # The second burl's own listen is refused: the file is held.
          Burl::Instance.listen(path).should be_nil
        end
        listener.take.should eq(["open #{path}"])
      ensure
        listener.close
      end
    end
  end

  it "reaches a no-file burl started under another cache with a link for the most recent burl" do
    listener = with_cache_env(short_dir) { Burl::Instance.listen_without_file.not_nil! }
    begin
      with_cache_env(short_dir) do
        Burl::Instance.deliver_to_most_recent("import burl://import/h:1/t").should be_true
      end
      listener.take.should eq(["import burl://import/h:1/t"])
    ensure
      listener.close
    end
  end

  it "still lets a burl under the same cache find the holder, as before" do
    with_notebook do |path|
      cache = short_dir
      listener = with_cache_env(cache) { Burl::Instance.listen(path).not_nil! }
      begin
        with_cache_env(cache) { Burl::Instance.holder?(path).should be_true }
      ensure
        listener.close
      end
      with_cache_env(cache) { Burl::Instance.holder?(path).should be_false }
    end
  end
end
