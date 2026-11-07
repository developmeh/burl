require "./spec_helper"
require "file_utils"
require "../src/burl_ui/settings"

# Two residuals of plan 285's SETTINGSATOMIC: a temporary left by a burl
# killed mid-save is swept by a later save, and a dangling settings.json
# symlink is written through rather than replaced by a regular file.

# The stderr examples run this spec binary again as a child with
# `BURL_UI_SPEC_SETTINGS_RESID` set: it loads that path, takes the font
# one size up, saves, and prints the save's result.

# Runs a save of `path` in a child; answers its stdout and stderr.
private def sr_child_save(path : String) : {String, String}
  stdout = IO::Memory.new
  stderr = IO::Memory.new
  Process.run(Process.executable_path.not_nil!,
    env: {"BURL_UI_SPEC_MODE" => "resid", "BURL_UI_SPEC_SETTINGS_RESID" => path}, output: stdout, error: stderr)
  {stdout.to_s, stderr.to_s}
end

private def with_sr_dir(&)
  dir = File.tempname("burl-settings-resid")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

# A pid no process holds: a child that has already exited and been
# reaped. Pids are handed out in rising order, so it is not reused in the
# few milliseconds an example takes.
private def sr_dead_pid : Int64
  child = Process.new("true")
  child.wait
  child.pid
end

private def sr_temp_name(pid : Int64) : String
  ".settings.json.#{pid}.#{Random::Secure.hex(4)}.tmp"
end

# Everything in `dir`, so an example can say a refused save left the
# file system as it found it.
private def sr_entries(dir : String) : Array(String)
  Dir.children(dir).sort
end

describe "Burl::UI::Settings#save, the temporary a killed save left" do
  it "deletes a temporary whose writer is gone" do
    with_sr_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":12}))
      stale = File.join(dir, sr_temp_name(sr_dead_pid))
      File.write(stale, %({"font_size":1))

      settings = Burl::UI::Settings.load(path)
      settings.increase_font!
      settings.save(path).should be_true

      File.exists?(stale).should be_false
      Burl::UI::Settings.load(path).font_size.should eq(13)
    end
  end

  it "keeps a temporary whose writer is still running" do
    with_sr_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":12}))
      writer = Process.new("sleep", ["60"])
      begin
        live = File.join(dir, sr_temp_name(writer.pid))
        File.write(live, %({"font_size":1))
        stale = File.join(dir, sr_temp_name(sr_dead_pid))
        File.write(stale, %({"font_size":1))

        settings = Burl::UI::Settings.load(path)
        settings.increase_font!
        settings.save(path).should be_true

        File.exists?(live).should be_true
        # The control: the same save did sweep, so the live one was kept
        # for its pid and not because nothing was swept.
        File.exists?(stale).should be_false
      ensure
        writer.terminate
        writer.wait
      end
    end
  end

  it "keeps a file that only looks like a temporary" do
    with_sr_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":12}))
      dead = sr_dead_pid
      others = [
        ".settings.json.#{dead}.tmp",                         # no hex
        ".settings.json.#{dead}.abcdefgh.tmp",                # not hex
        ".other.json.#{dead}.#{Random::Secure.hex(4)}.tmp",   # another file's
        "settings.json.#{dead}.#{Random::Secure.hex(4)}.tmp", # no dot
      ]
      others.each { |name| File.write(File.join(dir, name), "x") }
      # A directory by a temporary's name cannot be unlinked; the save goes on.
      shaped_dir = File.join(dir, sr_temp_name(dead))
      Dir.mkdir(shaped_dir)
      stale = File.join(dir, sr_temp_name(dead))
      File.write(stale, "x")

      settings = Burl::UI::Settings.load(path)
      settings.increase_font!
      settings.save(path).should be_true

      others.each { |name| File.exists?(File.join(dir, name)).should be_true }
      Dir.exists?(shaped_dir).should be_true
      File.exists?(stale).should be_false
    end
  end

  it "sweeps beside the file a symlinked settings.json points at" do
    with_sr_dir do |dir|
      real_dir = File.join(dir, "dotfiles")
      Dir.mkdir(real_dir)
      target = File.join(real_dir, "settings.json")
      File.write(target, %({"font_size":12}))
      path = File.join(dir, "settings.json")
      File.symlink(target, path)
      stale = File.join(real_dir, sr_temp_name(sr_dead_pid))
      File.write(stale, "x")

      settings = Burl::UI::Settings.load(path)
      settings.increase_font!
      settings.save(path).should be_true

      File.exists?(stale).should be_false
    end
  end
end

describe "Burl::UI::Settings#save, a dangling settings.json symlink" do
  it "writes through to the link's target when its directory exists, and the link stays a link" do
    with_sr_dir do |dir|
      real_dir = File.join(dir, "dotfiles")
      Dir.mkdir(real_dir)
      path = File.join(dir, "settings.json")
      # Relative, as `ln -s dotfiles/settings.json` makes it: resolved
      # against the link's own directory, not the working directory.
      File.symlink("dotfiles/settings.json", path)

      settings = Burl::UI::Settings.load(path)
      settings.increase_font!
      settings.save(path).should be_true

      File.symlink?(path).should be_true
      File.readlink(path).should eq("dotfiles/settings.json")
      Burl::UI::Settings.load(File.join(real_dir, "settings.json")).font_size.should eq(Burl::UI::Settings::DEFAULT_FONT_SIZE + 1)
    end
  end

  it "follows a chain of links to the last one's target" do
    with_sr_dir do |dir|
      real_dir = File.join(dir, "dotfiles")
      Dir.mkdir(real_dir)
      middle = File.join(dir, "middle.json")
      File.symlink(File.join(real_dir, "settings.json"), middle)
      path = File.join(dir, "settings.json")
      File.symlink("middle.json", path)

      settings = Burl::UI::Settings.load(path)
      settings.increase_font!
      settings.save(path).should be_true

      File.symlink?(path).should be_true
      File.symlink?(middle).should be_true
      File.exists?(File.join(real_dir, "settings.json")).should be_true
    end
  end

  it "refuses when the target's directory is missing, and touches nothing" do
    with_sr_dir do |dir|
      path = File.join(dir, "settings.json")
      File.symlink(File.join(dir, "not-checked-out", "settings.json"), path)
      before = sr_entries(dir)

      stdout, stderr = sr_child_save(path)

      stdout.should eq("false\n")
      stderr.should contain("#{File.join(dir, "not-checked-out")} does not exist")
      sr_entries(dir).should eq(before)
      File.readlink(path).should eq(File.join(dir, "not-checked-out", "settings.json"))
    end
  end

  it "refuses a loop of links, and touches nothing" do
    with_sr_dir do |dir|
      path = File.join(dir, "settings.json")
      other = File.join(dir, "other.json")
      File.symlink(other, path)
      File.symlink(path, other)
      before = sr_entries(dir)

      stdout, stderr = sr_child_save(path)

      stdout.should eq("false\n")
      stderr.should contain("Too many levels of symbolic links")
      sr_entries(dir).should eq(before)
      File.readlink(path).should eq(other)
    ensure
      # `FileUtils.rm_rf` cannot remove a directory holding a loop of
      # links, so `with_sr_dir` would leave this one behind.
      [path, other].each { |f| File.delete(f) if f && File.symlink?(f) }
    end
  end

  it "takes the same lock as a burl that sees the link resolved" do
    with_sr_dir do |dir|
      real_dir = File.join(dir, "dotfiles")
      Dir.mkdir(real_dir)
      path = File.join(dir, "settings.json")
      File.symlink(File.join(real_dir, "settings.json"), path)
      # The lock a burl takes once the target exists: beside the target.
      # A second open file is a second flock owner, even in one process.
      lock = File.open(File.join(real_dir, ".settings.json.lock"), "a")
      begin
        lock.flock_exclusive

        stdout, stderr = sr_child_save(path)
        stdout.should eq("false\n")
        stderr.should contain("another burl held #{File.join(real_dir, ".settings.json.lock")}")
        File.exists?(File.join(real_dir, "settings.json")).should be_false
      ensure
        lock.close
      end
      # The control: with the lock let go, the same save lands.
      settings = Burl::UI::Settings.load(path)
      settings.increase_font!
      settings.save(path).should be_true
      File.exists?(File.join(real_dir, "settings.json")).should be_true
    end
  end
end
