require "./spec_helper"
require "../src/burl/instance"

# The guards on the handoff socket's second site (plan 284): it is left
# out, and today's single socket is all there is, when it is the same
# directory as the first, or cannot be made.

private def with_cache_env(value : String, &)
  previous = ENV["XDG_CACHE_HOME"]?
  ENV["XDG_CACHE_HOME"] = value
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

private def short_dir : String
  dir = "/tmp/bg#{Random::Secure.hex(3)}"
  Dir.mkdir_p(dir)
  dir
end

describe "the handoff socket's second site, guarded (plan 284)" do
  it "is one site, and one socket, where the environment names the account's own cache" do
    home = short_dir
    with_account_home(home) do
      with_cache_env(File.join(home, ".cache")) do
        Burl::Instance.socket_dirs.size.should eq(1)
        path = File.join(short_dir, "n.burl")
        Burl::Database.create(path).close
        listener = Burl::Instance.listen(path).not_nil!
        begin
          listener.paths.size.should eq(1)
        ensure
          listener.close
        end
      end
    end
  end

  it "is one site where the account's cannot be made, and a listen still works" do
    blocker = File.join(short_dir, "f")
    File.write(blocker, "a file where a home would be")
    with_account_home(blocker) do
      with_cache_env(short_dir) do
        Burl::Instance.socket_dirs.size.should eq(1)
        listener = Burl::Instance.listen_without_file.not_nil!
        listener.close
      end
    end
  end

  it "is two sites otherwise, the environment's first" do
    with_cache_env(short_dir) do
      dirs = Burl::Instance.socket_dirs
      dirs.size.should eq(2)
      dirs.first.should eq(Burl::Database.lock_dir)
      dirs.last.should eq(Burl::Database.account_lock_dir)
    end
  end
end
