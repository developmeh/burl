require "./spec_helper"
require "file_utils"
require "../src/burl_ui/settings"

# Two burls saving at once both keep their keys (plan 285's SETTINGSATOMIC
# residual 1 and SETTINGBADJSON residual R1). Each example runs this spec
# binary again as a second burl, stopped inside its write, after it has
# read the file and before its rename. This process saves a different key
# meanwhile, then lets the child finish.

# `Settings.write_text`, stopped until told to go on. The child prints
# "paused" from inside the write and waits for a line on its stdin.
# `sl_wait` stands in for `LOCK_WAIT`, so an example can wait longer than
# a loaded machine needs or shorter than the child holds the lock.
# `sl_busy` counts the attempts that found the lock held, which says this
# process waited for the child rather than finishing first, and `sl_tries`
# counts every attempt. `sl_enolck` stands in for a filesystem that
# refuses `flock`.
class Burl::UI::Settings
  class_property sl_wait : Time::Span? = nil
  class_property sl_busy = 0
  class_property sl_tries = 0
  class_property sl_enolck = false

  protected def self.write_text(io : IO, text : String) : Nil
    if ENV["BURL_UI_SPEC_SETTINGS_PAUSE"]? && !ENV["BURL_UI_SPEC_SETTINGS_NO_PAUSE"]?
      STDOUT.puts "paused"
      STDOUT.flush
      STDIN.gets
    end
    previous_def
  end

  protected def self.lock_wait : Time::Span
    sl_wait || LOCK_WAIT
  end

  protected def self.try_lock(lock : File) : Nil
    self.sl_tries += 1
    raise IO::Error.from_os_error("flock", Errno::ENOLCK) if sl_enolck
    begin
      lock.flock_exclusive(blocking: false)
    rescue ex : IO::Error
      self.sl_busy += 1 if ex.os_error.in?(Errno::EAGAIN, Errno::EWOULDBLOCK)
      raise ex
    end
  end
end

# The second burl: loads the file, takes the font one size up, saves, and
# prints the save's result. With `BURL_UI_SPEC_SETTINGS_NO_PAUSE` also set
# it saves without stopping, for an example that reads its stderr.
if pause_path = ENV["BURL_UI_SPEC_SETTINGS_PAUSE"]?
  settings = Burl::UI::Settings.load(pause_path)
  settings.increase_font!
  STDOUT.puts settings.save(pause_path)
  STDOUT.flush
  LibC._exit(0)
end

private def with_sl_dir(&)
  dir = File.tempname("burl-settings-lock")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    Burl::UI::Settings.sl_wait = nil
    Burl::UI::Settings.sl_busy = 0
    Burl::UI::Settings.sl_tries = 0
    Burl::UI::Settings.sl_enolck = false
    FileUtils.rm_rf(dir)
  end
end

# Starts the second burl on `path` and returns once it is stopped inside
# its write. A child that never reaches the write fails here, rather than
# leaving an example to pass without the interleaving it is about.
private def sl_pause_child(path : String) : Process
  child = Process.new(Process.executable_path.not_nil!,
    env: {"BURL_UI_SPEC_SETTINGS_PAUSE" => path},
    input: Process::Redirect::Pipe, output: Process::Redirect::Pipe,
    error: Process::Redirect::Inherit)
  child.output.gets.should eq("paused")
  child
end

# Lets the stopped child finish, and answers what its save returned.
private def sl_finish_child(child : Process) : String?
  child.input.puts "go"
  child.input.flush
  result = child.output.gets
  child.wait
  result
end

# Saves `settings` in a fiber, and returns once that save has either
# finished or found the lock held: the point at which letting the child
# go on decides the order of the two writes. Without a lock the save
# finishes first, which is the lost update this spec is about.
private def sl_save_meanwhile(settings : Burl::UI::Settings, path : String) : Channel(Bool)
  done = Channel(Bool).new(1)
  finished = false
  spawn do
    saved = settings.save(path)
    finished = true
    done.send(saved)
  end
  deadline = Time.instant + 10.seconds
  until Burl::UI::Settings.sl_busy > 0 || finished
    raise "the save neither finished nor waited" if Time.instant > deadline
    sleep 1.millisecond
  end
  done
end

private def sl_fields(path : String) : Hash(String, JSON::Any)
  JSON.parse(File.read(path)).as_h
end

describe "Burl::UI::Settings#save, two burls at once" do
  it "keeps both keys when two burls each change a different one" do
    with_sl_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":12,"tab_size":4}))
      Burl::UI::Settings.sl_wait = 30.seconds
      this = Burl::UI::Settings.load(path)
      this.set_tab_size!(8)

      child = sl_pause_child(path)
      done = sl_save_meanwhile(this, path)
      sl_finish_child(child).should eq("true")
      done.receive.should be_true

      sl_fields(path).should eq({"font_size" => JSON::Any.new(13_i64), "tab_size" => JSON::Any.new(8_i64)})
      # This process found the lock held, so the child's write came first
      # and this one read it.
      Burl::UI::Settings.sl_busy.should be > 0
    end
  end

  it "keeps both keys when two burls loaded a broken file and each change a different one" do
    with_sl_dir do |dir|
      path = File.join(dir, "settings.json")
      broken = %({"font_size":12,)
      File.write(path, broken)
      Burl::UI::Settings.sl_wait = 30.seconds
      this = Burl::UI::Settings.load(path)
      this.set_tab_size!(8)

      child = sl_pause_child(path)
      done = sl_save_meanwhile(this, path)
      sl_finish_child(child).should eq("true")
      done.receive.should be_true

      fresh = sl_fields(path)
      fresh["font_size"].should eq(Burl::UI::Settings::DEFAULT_FONT_SIZE + 1)
      fresh["tab_size"].should eq(8)
      # The child moved the broken file aside once, and this process
      # merged into the child's fresh file rather than moving that too.
      bad = Dir.children(dir).select(&.starts_with?("settings.json.bad-"))
      bad.size.should eq(1)
      File.read(File.join(dir, bad.first)).should eq(broken)
      Burl::UI::Settings.sl_busy.should be > 0
    end
  end

  it "takes one lock for a symlinked settings.json and the file it points at" do
    with_sl_dir do |dir|
      dotfiles = File.join(dir, "dotfiles")
      config = File.join(dir, "config")
      Dir.mkdir_p(dotfiles)
      Dir.mkdir_p(config)
      real = File.join(dotfiles, "settings.json")
      File.write(real, %({"font_size":12,"tab_size":4}))
      link = File.join(config, "settings.json")
      File.symlink("../dotfiles/settings.json", link)
      Burl::UI::Settings.sl_wait = 30.seconds
      this = Burl::UI::Settings.load(link)
      this.set_tab_size!(8)

      child = sl_pause_child(real)
      done = sl_save_meanwhile(this, link)
      sl_finish_child(child).should eq("true")
      done.receive.should be_true

      File.symlink?(link).should be_true
      sl_fields(real).should eq({"font_size" => JSON::Any.new(13_i64), "tab_size" => JSON::Any.new(8_i64)})
      File.exists?(File.join(dotfiles, ".settings.json.lock")).should be_true
      Dir.children(config).should eq(["settings.json"])
    end
  end

  it "refuses a save when another burl holds the lock past the wait, and the next save lands" do
    with_sl_dir do |dir|
      path = File.join(dir, "settings.json")
      before = %({"font_size":12,"tab_size":4})
      File.write(path, before)
      Burl::UI::Settings.sl_wait = 50.milliseconds
      this = Burl::UI::Settings.load(path)
      this.set_tab_size!(8)

      child = sl_pause_child(path)
      begin
        this.save(path).should be_false
        File.read(path).should eq(before)
      ensure
        sl_finish_child(child).should eq("true")
      end

      # The refused save left its keys to save again.
      this.save(path).should be_true
      sl_fields(path).should eq({"font_size" => JSON::Any.new(13_i64), "tab_size" => JSON::Any.new(8_i64)})
    end
  end

  it "saves without the lock on a filesystem that refuses flock" do
    with_sl_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":12}))
      Burl::UI::Settings.sl_enolck = true
      this = Burl::UI::Settings.load(path)
      this.increase_font!
      this.save(path).should be_true
      sl_fields(path)["font_size"].should eq(13)
      # The refusal was reached, not skipped.
      Burl::UI::Settings.sl_tries.should eq(1)
    end
  end

  it "saves without the lock when the lock file cannot be opened, and says so" do
    with_sl_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":12}))
      lock = File.join(dir, ".settings.json.lock")
      File.write(lock, "")
      # As one left behind by a run as another user.
      File.chmod(lock, 0o000)

      stdout = IO::Memory.new
      stderr = IO::Memory.new
      Process.run(Process.executable_path.not_nil!,
        env: {"BURL_UI_SPEC_SETTINGS_PAUSE" => path, "BURL_UI_SPEC_SETTINGS_NO_PAUSE" => "1"},
        output: stdout, error: stderr)

      stdout.to_s.should eq("true\n")
      sl_fields(path)["font_size"].should eq(13)
      stderr.to_s.should contain("could not open #{lock}")
    end
  end

  it "saves without a word about the lock in a directory that cannot hold one" do
    with_sl_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":12}))
      File.chmod(dir, 0o555)
      stdout = IO::Memory.new
      stderr = IO::Memory.new
      begin
        Process.run(Process.executable_path.not_nil!,
          env: {"BURL_UI_SPEC_SETTINGS_PAUSE" => path, "BURL_UI_SPEC_SETTINGS_NO_PAUSE" => "1"},
          output: stdout, error: stderr)
      ensure
        File.chmod(dir, 0o755)
      end

      # `.replace` writes a writable file in place in a read-only directory.
      stdout.to_s.should eq("true\n")
      sl_fields(path)["font_size"].should eq(13)
      stderr.to_s.should eq("")
    end
  end
end
