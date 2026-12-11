require "./spec_helper"
require "../src/burl/build_version"

# The order a running burl-mcp uses to decide whether an installed build is
# newer than itself (MCPSELFUPGRADE, plan 284).
describe Burl::BuildVersion do
  it "orders releases and pre-releases as semver does" do
    v = ->(s : String) { Burl::BuildVersion.parse(s).not_nil! }
    (v.call("1.82.2") < v.call("1.83.0-rc1")).should be_true
    (v.call("1.83.0-rc1") < v.call("1.83.0-rc2")).should be_true
    (v.call("1.83.0-rc.2") < v.call("1.83.0-rc.10")).should be_true
    (v.call("1.83.0-rc1") < v.call("1.83.0")).should be_true
    (v.call("1.9.0") < v.call("1.10.0")).should be_true
    (v.call("1.83.0-1") < v.call("1.83.0-alpha")).should be_true
  end

  it "ignores build metadata, so two builds of one version are equal" do
    Burl::BuildVersion.parse("1.83.0+abc").should eq(Burl::BuildVersion.parse("1.83.0+def"))
    Burl::BuildVersion.newer?("1.83.0+def", "1.83.0+abc").should be_false
  end

  it "swaps only to a strictly newer build" do
    Burl::BuildVersion.newer?("1.83.0", "1.82.2").should be_true
    Burl::BuildVersion.newer?("1.82.2", "1.82.2").should be_false
    Burl::BuildVersion.newer?("1.82.1", "1.82.2").should be_false
    Burl::BuildVersion.refusal("1.82.1", "1.82.2").should eq("not_newer")
  end

  # burl-coordinator, 2026-12-10: a dev build can carry a format no release
  # writes, so handing it a real notebook migrates the file one way.
  it "never swaps onto a dev build, nor from one" do
    Burl::BuildVersion.newer?("1.84.0-dev", "1.82.2").should be_false
    Burl::BuildVersion.newer?("1.84.0-dev.3+abc", "1.82.2").should be_false
    Burl::BuildVersion.newer?("1.84.0", "1.83.0-dev").should be_false
    Burl::BuildVersion.refusal("1.84.0-dev", "1.82.2").should eq("dev_build")
  end

  it "never swaps when a version does not parse" do
    Burl::BuildVersion.parse("dev").should be_nil
    Burl::BuildVersion.parse("burl-mcp 1.2.3").should be_nil
    Burl::BuildVersion.newer?("1.84.0", "dev").should be_false
    Burl::BuildVersion.newer?("dev", "1.82.2").should be_false
    Burl::BuildVersion.refusal("1.84.0", "dev").should eq("unparsed_version")
  end

  it "reads a binary's version from --version, and nil from one that is not a burl" do
    dir = File.tempname("burl-version-spec")
    Dir.mkdir(dir)
    begin
      script = File.join(dir, "burl-mcp")
      File.write(script, "#!/bin/sh\necho 'burl-mcp 9.9.9'\n")
      File.chmod(script, 0o755)
      Burl::BuildVersion.of_binary(script).should eq("9.9.9")

      silent = File.join(dir, "fails")
      File.write(silent, "#!/bin/sh\nexit 3\n")
      File.chmod(silent, 0o755)
      Burl::BuildVersion.of_binary(silent).should be_nil

      Burl::BuildVersion.of_binary(File.join(dir, "missing")).should be_nil

      slow = File.join(dir, "slow")
      File.write(slow, "#!/bin/sh\nsleep 5\necho 'burl-mcp 9.9.9'\n")
      File.chmod(slow, 0o755)
      Burl::BuildVersion.of_binary(slow, timeout: 0.2.seconds).should be_nil
    ensure
      FileUtils.rm_rf(dir)
    end
  end
end
