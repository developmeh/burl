require "./spec_helper"
require "file_utils"
require "../src/burl/serve"

# Plan 2622, HK1b: serve_host_key and serve_host_key_ed25519 are each
# created whole, by a temp file linked to its name, so the first creator
# wins, every creator serves what is on disk, and no file there is
# written over. `before_link` is the seam that puts a second creator
# between the first one's temp file and its link, in one fiber.

# A config directory that is not the person's own, as serve_spec's.
private def hk1b_with_config(&)
  base = File.tempname("burl-spec-hk1b-config")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = base
  begin
    yield base
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(base)
  end
end

private def hk1b_public_key_of(text : String) : Bytes
  Burl::Serve::HostKeyPair.from_seed(Base64.decode(text.strip)).public_key
end

private class Hk1bCrash < Exception; end

describe "a host key pair file created by two processes at once (plan 2622, HK1b)" do
  it "ends with one pair on disk, and both creators hold it" do
    hk1b_with_config do
      path = Burl::Serve::HostKeyPair.path
      second = nil.as(Burl::Serve::HostKeyPair?)
      first = Burl::Serve::HostKeyPair.load(path, before_link: ->(_temp : String) {
        second = Burl::Serve::HostKeyPair.load(path)
        nil
      })
      on_disk = hk1b_public_key_of(File.read(path))
      second.not_nil!.public_key.should eq(on_disk)
      first.public_key.should eq(on_disk)
    end
  end

  it "never serves the bytes of the creator that lost" do
    hk1b_with_config do
      path = Burl::Serve::HostKeyPair.path
      lost = ""
      held = Burl::Serve::HostKeyPair.load(path, before_link: ->(temp : String) {
        lost = File.read(temp)
        Burl::Serve::HostKeyPair.load(path)
        nil
      })
      lost.should_not be_empty
      File.read(path).should_not eq(lost)
      held.public_key.should_not eq(hk1b_public_key_of(lost))
    end
  end

  it "leaves only the two key files in the folder" do
    hk1b_with_config do
      path = Burl::Serve::HostKeyPair.path
      Burl::Serve::HostKey.load(Burl::Serve::HostKey.path, path, before_link: ->(_temp : String) {
        Burl::Serve::HostKeyPair.load(path)
        nil
      })
      Dir.children(File.dirname(path)).sort.should eq(["serve_host_key", "serve_host_key_ed25519"])
    end
  end
end

describe "serve_host_key created by two processes at once (plan 2622, HK1b)" do
  it "ends with one key and one pair on disk, and both creators hold them" do
    hk1b_with_config do
      key_path = Burl::Serve::HostKey.path
      pair_path = Burl::Serve::HostKeyPair.path
      lost = ""
      second = nil.as(Burl::Serve::HostKey?)
      first = Burl::Serve::HostKey.load(key_path, pair_path, before_link: ->(temp : String) {
        if second.nil?
          lost = File.read(temp)
          second = Burl::Serve::HostKey.load(key_path, pair_path)
        end
        nil
      })
      on_disk = File.read(key_path).strip
      lost.strip.should_not eq(on_disk)
      first.hex.should eq(on_disk)
      second.not_nil!.hex.should eq(on_disk)
      first.pair.public_key.should eq(second.not_nil!.pair.public_key)
      first.pair.public_key.should eq(hk1b_public_key_of(File.read(pair_path)))
    end
  end
end

describe "a key file that is already there (plan 2622, HK1b)" do
  it "is read and never written, for the pair" do
    hk1b_with_config do
      path = Burl::Serve::HostKeyPair.path
      Dir.mkdir_p(File.dirname(path))
      seed = Random::Secure.random_bytes(32)
      File.write(path, Base64.strict_encode(seed) + "\n", perm: 0o600)
      before = File.info(path)
      linked = false
      pair = Burl::Serve::HostKeyPair.load(path, before_link: ->(_temp : String) { linked = true; nil })
      linked.should be_false
      pair.public_key.should eq(Burl::Serve::HostKeyPair.from_seed(seed).public_key)
      after = File.info(path)
      after.same_file?(before).should be_true
      after.modification_time.should eq(before.modification_time)
    end
  end

  it "is read and never written, for serve_host_key" do
    hk1b_with_config do
      path = Burl::Serve::HostKey.path
      Dir.mkdir_p(File.dirname(path))
      hex = "2c40a73fd689e157ec90a04b0548fe32637de5e02a5188824ad1f80bc7274340"
      File.write(path, hex + "\n", perm: 0o600)
      Burl::Serve::HostKeyPair.load
      before = File.info(path)
      linked = false
      key = Burl::Serve::HostKey.load(before_link: ->(_temp : String) { linked = true; nil })
      linked.should be_false
      key.hex.should eq(hex)
      File.read(path).should eq(hex + "\n")
      File.info(path).same_file?(before).should be_true
    end
  end
end

describe "a key file creator that stops before its link (plan 2622, HK1b)" do
  it "leaves no pair file and no temp file behind" do
    hk1b_with_config do
      path = Burl::Serve::HostKeyPair.path
      expect_raises(Hk1bCrash) do
        Burl::Serve::HostKeyPair.load(path, before_link: ->(_temp : String) { raise Hk1bCrash.new })
      end
      File.exists?(path).should be_false
      Dir.children(File.dirname(path)).should be_empty
    end
  end

  it "leaves no serve_host_key behind, and the next load creates a whole one" do
    hk1b_with_config do
      path = Burl::Serve::HostKey.path
      expect_raises(Hk1bCrash) do
        Burl::Serve::HostKey.load(before_link: ->(_temp : String) { raise Hk1bCrash.new })
      end
      File.exists?(path).should be_false
      key = Burl::Serve::HostKey.load
      File.read(path).should eq(key.hex + "\n")
      (File.info(path).permissions.value & 0o777).should eq(0o600)
    end
  end
end

describe "an empty or short serve_host_key (plan 2622, HK1b)" do
  it "gets a new key written into the empty file in place" do
    hk1b_with_config do
      path = Burl::Serve::HostKey.path
      Dir.mkdir_p(File.dirname(path))
      File.write(path, "", perm: 0o600)
      before = File.info(path)
      key = Burl::Serve::HostKey.load
      File.read(path).should eq(key.hex + "\n")
      File.info(path).same_file?(before).should be_true
    end
  end

  it "is refused when short, and left as it is" do
    hk1b_with_config do
      path = Burl::Serve::HostKey.path
      Dir.mkdir_p(File.dirname(path))
      File.write(path, "2c40a73f\n", perm: 0o600)
      expect_raises(ArgumentError, "a host key is 64 hex characters") { Burl::Serve::HostKey.load }
      File.read(path).should eq("2c40a73f\n")
    end
  end
end

describe "a HostKey and its pair (plan 2622, HK1b)" do
  it "holds the pair on disk when loaded, and a pair of its own when generated" do
    hk1b_with_config do
      loaded = Burl::Serve::HostKey.load
      loaded.pair.public_key.should eq(hk1b_public_key_of(File.read(Burl::Serve::HostKeyPair.path)))
      Burl::Serve::HostKey.generate.pair.public_key.should_not eq(loaded.pair.public_key)
    end
  end
end
