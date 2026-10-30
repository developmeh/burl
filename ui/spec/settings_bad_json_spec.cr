require "./spec_helper"
require "file_utils"
require "../src/burl_ui/settings"

# A settings.json that is not a JSON object loads as the defaults, and the
# next save moves it aside to `settings.json.bad-<time>` before writing a
# fresh file, so a hand edit with a stray comma is never lost (Paul's
# ruling on plan 285's SETTINGBADJSON, 2026-10-30).

# `Settings.bad_name_time`, fixed when asked, so an example can put an
# earlier .bad file at exactly the name a save would choose.
class Burl::UI::Settings
  class_property sb_now : Time? = nil

  protected def self.bad_name_time : Time
    sb_now || previous_def
  end

  def self.sb_move_aside(path : String)
    move_aside(path)
  end
end

# The stderr examples run this spec binary again as a child with
# `BURL_UI_SPEC_SETTINGS_BAD` set, because the line goes to the real
# stderr. The child loads, changes one setting, saves, prints the save's
# result on stdout and exits before any example runs.
if bad_path = ENV["BURL_UI_SPEC_SETTINGS_BAD"]?
  settings = Burl::UI::Settings.load(bad_path)
  settings.increase_font!
  STDOUT.puts settings.save(bad_path)
  STDOUT.flush
  LibC._exit(0)
end

private def with_sb_dir(&)
  dir = File.tempname("burl-settings-bad")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    Dir.glob(File.join(dir, "**", "*"), match: File::MatchOptions::DotFiles).each do |entry|
      File.chmod(entry, 0o755) if Dir.exists?(entry) && !File.symlink?(entry)
    end
    File.chmod(dir, 0o755)
    FileUtils.rm_rf(dir)
  end
end

# Every file in `dir` but the lock a save takes (`Settings.locked`),
# which is left in place, empty, by design.
private def sb_files(dir : String) : Array(String)
  Dir.children(dir) - [".settings.json.lock"]
end

# The .bad files in `dir`, sorted by name.
private def sb_bad_files(dir : String) : Array(String)
  Dir.children(dir).select(&.starts_with?("settings.json.bad-")).sort
end

# Runs a save of `path` in a child; answers its stdout and stderr.
private def sb_child_save(path : String) : {String, String}
  stdout = IO::Memory.new
  stderr = IO::Memory.new
  status = Process.run(Process.executable_path.not_nil!,
    env: {"BURL_UI_SPEC_SETTINGS_BAD" => path}, output: stdout, error: stderr)
  status.success?.should be_true
  {stdout.to_s, stderr.to_s}
end

SB_BROKEN = %({"font_size": 12,\n "theme": "one-light",\n})

describe "Burl::UI::Settings, a settings.json that is not JSON" do
  it "loads the defaults and leaves the file alone until a save" do
    with_sb_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, SB_BROKEN)

      settings = Burl::UI::Settings.load(path)

      settings.font_size.should eq(Burl::UI::Settings::DEFAULT_FONT_SIZE)
      File.read(path).should eq(SB_BROKEN)
      sb_bad_files(dir).should be_empty
    end
  end

  it "moves the file aside on the next save, byte for byte, and writes a fresh one" do
    with_sb_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, SB_BROKEN)
      settings = Burl::UI::Settings.load(path)
      settings.increase_font!
      settings.save(path).should be_true

      bad = sb_bad_files(dir)
      bad.size.should eq(1)
      bad.first.should match(/\Asettings\.json\.bad-\d{8}-\d{6}\z/)
      File.read(File.join(dir, bad.first)).should eq(SB_BROKEN)
      Burl::UI::Settings.load(path).font_size.should eq(Burl::UI::Settings::DEFAULT_FONT_SIZE + 1)
    end
  end

  it "names the .bad file for the time of the save, so the names sort by age" do
    with_sb_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, SB_BROKEN)
      Burl::UI::Settings.sb_now = Time.local(2026, 10, 30, 9, 5, 7)
      begin
        Burl::UI::Settings.load(path).save(path).should be_true
      ensure
        Burl::UI::Settings.sb_now = nil
      end
      sb_bad_files(dir).should eq(["settings.json.bad-20261030-090507"])
    end
  end

  it "never overwrites an earlier .bad file of the same name" do
    with_sb_dir do |dir|
      path = File.join(dir, "settings.json")
      first = File.join(dir, "settings.json.bad-20261030-090507")
      second = File.join(dir, "settings.json.bad-20261030-090507-2")
      File.write(first, "earlier one")
      File.write(second, "earlier two")
      File.write(path, SB_BROKEN)
      Burl::UI::Settings.sb_now = Time.local(2026, 10, 30, 9, 5, 7)
      begin
        Burl::UI::Settings.load(path).save(path).should be_true
      ensure
        Burl::UI::Settings.sb_now = nil
      end
      File.read(first).should eq("earlier one")
      File.read(second).should eq("earlier two")
      File.read(File.join(dir, "settings.json.bad-20261030-090507-3")).should eq(SB_BROKEN)
    end
  end

  it "moves aside a file that is JSON but not an object" do
    with_sb_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %([12]))
      Burl::UI::Settings.load(path).save(path).should be_true
      bad = sb_bad_files(dir)
      bad.size.should eq(1)
      File.read(File.join(dir, bad.first)).should eq(%([12]))
    end
  end

  it "says on one stderr line what it did, naming the .bad file" do
    with_sb_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, SB_BROKEN)

      stdout, stderr = sb_child_save(path)

      stdout.should eq("true\n")
      bad = File.join(dir, sb_bad_files(dir).first)
      stderr.lines.size.should eq(1)
      stderr.should contain(bad)
      stderr.should contain("is not a JSON object")
    end
  end

  it "keeps the file's mode on the fresh file" do
    with_sb_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, SB_BROKEN)
      File.chmod(path, 0o640)
      Burl::UI::Settings.load(path).save(path).should be_true
      File.info(path).permissions.value.should eq(0o640)
      File.info(File.join(dir, sb_bad_files(dir).first)).permissions.value.should eq(0o640)
    end
  end

  # The link's target is what holds the person's text, so that is what
  # moves; the link keeps pointing at the same name, which now holds the
  # fresh file.
  it "moves aside a symlink's target, and the link still points at the fresh file" do
    with_sb_dir do |dir|
      dotfiles = File.join(dir, "dotfiles")
      config = File.join(dir, "config")
      Dir.mkdir_p(dotfiles)
      Dir.mkdir_p(config)
      real = File.join(dotfiles, "settings.json")
      File.write(real, SB_BROKEN)
      link = File.join(config, "settings.json")
      File.symlink("../dotfiles/settings.json", link)

      settings = Burl::UI::Settings.load(link)
      settings.increase_font!
      settings.save(link).should be_true

      File.symlink?(link).should be_true
      File.readlink(link).should eq("../dotfiles/settings.json")
      sb_bad_files(config).should be_empty
      bad = sb_bad_files(dotfiles)
      bad.size.should eq(1)
      File.read(File.join(dotfiles, bad.first)).should eq(SB_BROKEN)
      Burl::UI::Settings.load(link).font_size.should eq(Burl::UI::Settings::DEFAULT_FONT_SIZE + 1)
    end
  end

  # The rename that moves the file aside needs the directory, so here the
  # save is refused rather than written over the person's text in place.
  it "refuses the save when the directory is read-only, and says so on stderr" do
    with_sb_dir do |dir|
      config = File.join(dir, "config")
      Dir.mkdir_p(config)
      path = File.join(config, "settings.json")
      File.write(path, SB_BROKEN)
      File.chmod(path, 0o644)
      File.chmod(config, 0o555)

      stdout, stderr = sb_child_save(path)

      stdout.should eq("false\n")
      File.read(path).should eq(SB_BROKEN)
      Dir.children(config).should eq(["settings.json"])
      stderr.lines.size.should eq(1)
      stderr.should contain(path)
      stderr.should contain("is not a JSON object")
    end
  end

  it "counts a dangling symlink at the .bad name as taken" do
    with_sb_dir do |dir|
      path = File.join(dir, "settings.json")
      first = File.join(dir, "settings.json.bad-20261030-090507")
      File.symlink("nowhere", first)
      File.write(path, SB_BROKEN)
      Burl::UI::Settings.sb_now = Time.local(2026, 10, 30, 9, 5, 7)
      begin
        Burl::UI::Settings.load(path).save(path).should be_true
      ensure
        Burl::UI::Settings.sb_now = nil
      end
      File.readlink(first).should eq("nowhere")
      File.read(File.join(dir, "settings.json.bad-20261030-090507-2")).should eq(SB_BROKEN)
    end
  end

  # Another burl may have moved the file aside and written a fresh one
  # between this save's read and its move; that fresh file is not moved.
  it "does not move a file that parses by the time it would be moved" do
    with_sb_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":12}))
      Burl::UI::Settings.sb_move_aside(path).should eq({path, nil})
      Dir.children(dir).should eq(["settings.json"])
      File.read(path).should eq(%({"font_size":12}))
    end
  end

  # A file that turned unreadable after load is not known to be broken,
  # so it is neither moved nor written over.
  it "refuses the save when the file cannot be read, and does not move it" do
    with_sb_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":12}))
      settings = Burl::UI::Settings.load(path)
      settings.increase_font!
      File.chmod(path, 0o200)
      settings.save(path).should be_false
      File.chmod(path, 0o644)
      File.read(path).should eq(%({"font_size":12}))
      sb_files(dir).should eq(["settings.json"])
    end
  end

  it "refuses a read-only file, and does not move it" do
    with_sb_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, SB_BROKEN)
      File.chmod(path, 0o444)
      settings = Burl::UI::Settings.load(path)
      settings.increase_font!
      settings.save(path).should be_false
      File.read(path).should eq(SB_BROKEN)
      sb_files(dir).should eq(["settings.json"])
    end
  end
end

describe "Burl::UI::Settings, a settings.json that parses" do
  {
    "a wrong-typed value"   => %({"font_size":12,"show_note_ids":"yes"}),
    "an out-of-range value" => %({"font_size":12,"image_scale_percent":150}),
    "plain values"          => %({"font_size":12}),
  }.each do |what, text|
    it "with #{what} is saved in place, with no .bad file" do
      with_sb_dir do |dir|
        path = File.join(dir, "settings.json")
        File.write(path, text)
        settings = Burl::UI::Settings.load(path)
        settings.increase_font!
        settings.save(path).should be_true
        sb_files(dir).should eq(["settings.json"])
        Burl::UI::Settings.load(path).font_size.should eq(13)
      end
    end
  end

  it "says nothing on stderr when it saves" do
    with_sb_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":12}))
      stdout, stderr = sb_child_save(path)
      stdout.should eq("true\n")
      stderr.should eq("")
    end
  end
end
