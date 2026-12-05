require "./spec_helper"
require "../src/burl_ui/puml_dot"

# Plan 1591 slice 4: which Graphviz `dot` draws a state or C4 fence. A
# release ships one beside burl-ui; a nix build has the one it pinned.

private def pd_exe(dir : String, name : String) : String
  path = File.join(dir, name)
  File.write(path, "#!#{Process.find_executable("sh").not_nil!}\nexit 0\n")
  File.chmod(path, 0o755)
  path
end

private def pd_dir(& : String ->) : Nil
  dir = File.tempname("burl-spec-pumldot")
  Dir.mkdir(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

describe Burl::UI::PumlDot do
  it "takes the dot shipped beside burl-ui ahead of the pinned one" do
    pd_dir do |dir|
      exe = pd_exe(dir, "burl-ui")
      shipped = pd_exe(dir, "dot")
      pinned = pd_exe(dir, "pinned-dot")
      Burl::UI::PumlDot.path(exe, pinned).should eq(shipped)
    end
  end

  it "takes the pinned dot when none is shipped" do
    pd_dir do |dir|
      exe = pd_exe(dir, "burl-ui")
      pinned = pd_exe(dir, "pinned-dot")
      Burl::UI::PumlDot.path(exe, pinned).should eq(pinned)
    end
  end

  # A release's burl-ui still carries the store path it was built with,
  # which the host does not have.
  it "skips a pinned path that is not on this machine, and a shipped file that does not run" do
    pd_dir do |dir|
      exe = pd_exe(dir, "burl-ui")
      File.write(File.join(dir, "dot"), "not a program")
      Burl::UI::PumlDot.path(exe, "/nonexistent/burl-spec/graphviz/bin/dot").should be_nil
      Burl::UI::PumlDot.path(exe, "").should be_nil
    end
  end
end
