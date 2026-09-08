require "./spec_helper"
require "../src/burl/serve"

# Runs the block with `name` set to `value`, or unset when `value` is
# nil, and puts the environment back afterwards however the block ends.
#
# Restoring matters more here than in most helpers: every other suite in
# this directory relies on `XDG_CONFIG_HOME` pointing at a sandbox (see
# `spec_helper.cr`), so a spec that left one of these variables changed
# would not fail here -- it would make some *later* file write into a
# developer's real `~/.config`, which is the failure `Burl::Paths`' own
# header is about.
private def with_env(name : String, value : String?, &)
  had = ENV.has_key?(name)
  previous = ENV[name]?
  value ? (ENV[name] = value) : ENV.delete(name)
  begin
    yield
  ensure
    if had
      ENV[name] = previous.not_nil!
    else
      ENV.delete(name)
    end
  end
end

# Ticket #94. These assert the rule the module's header calls a
# correctness rule rather than a convention: **the environment is
# consulted on every platform, and only the fallback branches.**
#
# That is worth a spec rather than a comment because of how it would
# fail. Every suite in this repo, and every render scenario, isolates
# itself by pointing `XDG_CONFIG_HOME` (and `XDG_STATE_HOME`, and the
# `BURL_UI_*` overrides) at a temporary directory. A platform branch
# written the obvious way round -- `{% if flag?(:darwin) %} Library/...
# {% else %} ENV[...] {% end %}` -- would stop reading the variable on
# one platform, start writing the developer's real home directory during
# `nix flake check`, and **every check would still pass**. Nothing else
# in the tree would notice, because nothing else asserts that the
# variable is read at all.
describe Burl::Paths do
  describe "the environment comes first" do
    it "uses XDG_CONFIG_HOME, XDG_CACHE_HOME and XDG_STATE_HOME when they are set" do
      with_env("XDG_CONFIG_HOME", "/tmp/spec-config") do
        Burl::Paths.config_dir.should eq("/tmp/spec-config/burl")
      end
      with_env("XDG_CACHE_HOME", "/tmp/spec-cache") do
        Burl::Paths.cache_dir.should eq("/tmp/spec-cache/burl")
      end
      with_env("XDG_STATE_HOME", "/tmp/spec-state") do
        Burl::Paths.state_dir.should eq("/tmp/spec-state/burl")
      end
    end

    # The fixture has to fire in both directions or the example above
    # proves nothing: a `config_dir` that ignored the variable and
    # happened to return the same string would pass it. Two different
    # values, one after the other, is what makes it an assertion about
    # the *variable* rather than about a constant.
    it "follows the variable when it moves" do
      first = with_env("XDG_CONFIG_HOME", "/tmp/spec-one") { Burl::Paths.config_dir }
      second = with_env("XDG_CONFIG_HOME", "/tmp/spec-two") { Burl::Paths.config_dir }
      first.should eq("/tmp/spec-one/burl")
      second.should eq("/tmp/spec-two/burl")
      first.should_not eq(second)
    end

    # `backend/`'s three call sites spelled this longhand
    # (`base = nil if base.try(&.empty?)`) and `ui/`'s two used
    # `.presence`; the seam keeps the rule and one spelling. An empty
    # string means "unset" to every other XDG consumer, and treating it
    # as a real base would resolve every path to `/burl`.
    it "treats an empty variable as unset, not as an empty base" do
      with_env("XDG_CONFIG_HOME", "") do
        Burl::Paths.config_dir.should_not eq("/burl")
        Burl::Paths.config_dir.should eq(File.join(Path.home.to_s, ".config", "burl"))
      end
    end
  end

  # Pure relocation is the whole of #94's risk: `Database.lock_dir`'s
  # comment calls a base directory "a compatibility surface, not a
  # detail", because two burl versions that disagree about one do not
  # exclude each other -- and a version that moved `device_id` would
  # mint a new device identity rather than read the existing one. So the
  # Linux answers are asserted literally rather than derived, which is
  # the only phrasing that can fail if someone edits the fallback.
  describe "the Linux answers, which #94 did not change" do
    it "falls back to the XDG defaults with nothing set" do
      with_env("XDG_CONFIG_HOME", nil) do
        Burl::Paths.config_dir.should eq(File.join(Path.home.to_s, ".config", "burl"))
      end
      with_env("XDG_CACHE_HOME", nil) do
        Burl::Paths.cache_dir.should eq(File.join(Path.home.to_s, ".cache", "burl"))
      end
      with_env("XDG_STATE_HOME", nil) do
        Burl::Paths.state_dir.should eq(File.join(Path.home.to_s, ".local", "state", "burl"))
      end
    end
  end

  # The seam is only a seam if the callers actually ask it. Each of
  # these used to spell the rule itself, and the point of the ticket is
  # that they no longer can disagree -- so the assertion is that moving
  # the variable moves *them*, not merely that they return a plausible
  # string.
  describe "every caller is behind it" do
    it "moves device_id, the host key and known_hosts with XDG_CONFIG_HOME" do
      with_env("XDG_CONFIG_HOME", "/tmp/spec-seam") do
        Burl::DeviceId.path.should eq("/tmp/spec-seam/burl/device_id")
        Burl::Serve::HostKey.path.should eq("/tmp/spec-seam/burl/serve_host_key")
        Burl::Serve::KnownHosts.path.should eq("/tmp/spec-seam/burl/known_hosts")
      end
    end

    it "moves the save lock with XDG_CACHE_HOME" do
      with_env("XDG_CACHE_HOME", "/tmp/spec-seam-cache") do
        Burl::Database.lock_dir.should eq("/tmp/spec-seam-cache/burl/locks")
      end
    end
  end
end
