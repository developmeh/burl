require "./spec_helper"
require "file_utils"
require "../src/burl_ui/settings"

# A save replaces settings.json whole or not at all (plan 285's
# SETTINGSATOMIC). A plain `File.write` truncates the file first, so a burl
# killed during a save left a short file, which loads as the defaults.

# `Settings.write_text`, stopped halfway when asked. The kill example runs
# this spec binary again as a child, in mode "half" with
# `BURL_UI_SPEC_SETTINGS_HALF` naming the file (spec/support/child_modes.cr
# says how a child knows it is one). The child's save writes half the
# text, says "half" and the file it is writing, and waits to be killed. A kill
# has to come from another process, because the point is a writer that
# never reaches its next line. `st_fail_write` makes the write raise
# instead, in this process.
#
# Only a write beside the settings.json named by the variable stops. Any
# other save the child happens to make goes through whole, so it cannot
# answer for the one the example is waiting on.
class Burl::UI::Settings
  class_property st_fail_write = false

  protected def self.write_text(io : IO, text : String) : Nil
    raise IO::Error.new("st_fail_write") if st_fail_write
    if UISpecChild.mode?("half") && (half = ENV["BURL_UI_SPEC_SETTINGS_HALF"]?) &&
       io.is_a?(File) && File.dirname(io.path) == File.realpath(File.dirname(half))
      io.print(text[0, text.size // 2])
      io.flush
      STDOUT.puts "half #{io.path}"
      STDOUT.flush
      sleep
    end
    previous_def
  end
end

private def with_st_dir(&)
  dir = File.tempname("burl-settings-atomic")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    # A read-only example leaves the directory unwritable; make it
    # writable again or the cleanup cannot delete what is in it.
    Dir.glob(File.join(dir, "**", "*"), match: File::MatchOptions::DotFiles).each do |entry|
      File.chmod(entry, 0o755) if Dir.exists?(entry) && !File.symlink?(entry)
    end
    File.chmod(dir, 0o755)
    FileUtils.rm_rf(dir)
  end
end

# Every file in `dir` that a save's temporary could be.
private def st_temporaries(dir : String) : Array(String)
  Dir.children(dir).select(&.ends_with?(".tmp"))
end

# The file a second burl reading `path` would see, as the font size it loads.
private def st_font_size(path : String) : Int32
  Burl::UI::Settings.load(path).font_size
end

describe "Burl::UI::Settings#save, all or nothing" do
  it "leaves the old file whole when the writer is killed halfway through a save" do
    with_st_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":12,"theme":"one-light"}))
      before = File.read(path)

      child = Process.new(Process.executable_path.not_nil!,
        env: {"BURL_UI_SPEC_MODE" => "half", "BURL_UI_SPEC_SETTINGS_HALF" => path},
        output: Process::Redirect::Pipe, error: Process::Redirect::Inherit)
      begin
        # The child prints "half" and its temporary's path only from inside
        # the write, so a child that never reached it fails here rather than
        # passing below. A child that never prints anything fails after 30 s
        # instead of holding the suite.
        said = Channel(String?).new
        spawn { said.send(child.output.gets) }
        line = select
        when heard = said.receive then heard
        when timeout(30.seconds) then "nothing from the child in 30 s"
        end
        line.to_s.should start_with("half ")
        File.dirname(line.to_s.lchop("half ")).should eq(File.realpath(dir))
        Process.signal(Signal::KILL, child.pid)
        child.wait.signal_exit?.should be_true
      ensure
        child.terminate unless child.terminated?
      end

      File.read(path).should eq(before)
      st_font_size(path).should eq(12)
      # The half went to a temporary, which the kill left behind.
      temps = st_temporaries(dir)
      temps.size.should eq(1)
      File.read(File.join(dir, temps.first)).should eq(%({"font_size":13,"t))
    end
  end

  it "writes the new file when the writer is not killed" do
    with_st_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":12,"theme":"one-light"}))
      settings = Burl::UI::Settings.load(path)
      settings.increase_font!
      settings.save(path).should be_true
      st_font_size(path).should eq(13)
      Burl::UI::Settings.load(path).theme.should eq("one-light")
      st_temporaries(dir).should be_empty
    end
  end

  it "keeps a symlinked settings.json a symlink, and writes through it" do
    with_st_dir do |dir|
      dotfiles = File.join(dir, "dotfiles")
      config = File.join(dir, "config")
      Dir.mkdir_p(dotfiles)
      Dir.mkdir_p(config)
      real = File.join(dotfiles, "settings.json")
      File.write(real, %({"font_size":12}))
      link = File.join(config, "settings.json")
      File.symlink("../dotfiles/settings.json", link)

      settings = Burl::UI::Settings.load(link)
      settings.increase_font!
      settings.save(link).should be_true

      File.symlink?(link).should be_true
      File.readlink(link).should eq("../dotfiles/settings.json")
      st_font_size(real).should eq(13)
      # The temporary was made beside the real file, and is gone.
      st_temporaries(dotfiles).should be_empty
      st_temporaries(config).should be_empty
    end
  end

  it "keeps the file's mode" do
    with_st_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":12}))
      # Not 0o644 or 0o600, so neither a 022 nor a 077 umask produces it
      # by default.
      File.chmod(path, 0o640)
      settings = Burl::UI::Settings.load(path)
      settings.increase_font!
      settings.save(path).should be_true
      st_font_size(path).should eq(13)
      File.info(path).permissions.value.should eq(0o640)
    end
  end

  # home-manager links settings.json into the nix store, which is a
  # read-only directory holding a read-only file. Both are stood in for
  # here by chmod.
  it "refuses a read-only target, and the change holds in memory" do
    with_st_dir do |dir|
      store = File.join(dir, "store")
      config = File.join(dir, "config")
      Dir.mkdir_p(store)
      Dir.mkdir_p(config)
      real = File.join(store, "settings.json")
      File.write(real, %({"font_size":12}))
      before = File.read(real)
      File.chmod(real, 0o444)
      File.chmod(store, 0o555)
      link = File.join(config, "settings.json")
      File.symlink(real, link)

      settings = Burl::UI::Settings.load(link)
      settings.increase_font!
      settings.save(link).should be_false

      settings.font_size.should eq(13)
      File.symlink?(link).should be_true
      File.read(real).should eq(before)
      st_temporaries(store).should be_empty
      st_temporaries(config).should be_empty
    end
  end

  # The rename needs only the directory to be writable, so this is the
  # case the writability check exists for.
  it "refuses a read-only file in a writable directory" do
    with_st_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":12}))
      before = File.read(path)
      File.chmod(path, 0o444)

      settings = Burl::UI::Settings.load(path)
      settings.increase_font!
      settings.save(path).should be_false

      settings.font_size.should eq(13)
      File.read(path).should eq(before)
      File.info(path).permissions.value.should eq(0o444)
      st_temporaries(dir).should be_empty
    end
  end

  # Plan 285 SETTINGSATOMIC (4), REVIEW 1604 Q17: a refused save tells
  # `on_refused` why, so the footer can say the change holds for this
  # session only. The callers of `#save` ignore its result, which is why the
  # reason comes out through the callback.
  it "gives on_refused the reason when it refuses a read-only file" do
    with_st_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":12}))
      File.chmod(path, 0o444)

      settings = Burl::UI::Settings.load(path)
      reasons = [] of String
      settings.on_refused = ->(reason : String) { reasons << reason; nil }
      settings.increase_font!
      settings.save(path).should be_false

      reasons.should eq ["settings.json is not writable"]
    end
  end

  it "does not call on_refused when the save goes through" do
    with_st_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":12}))

      settings = Burl::UI::Settings.load(path)
      reasons = [] of String
      settings.on_refused = ->(reason : String) { reasons << reason; nil }
      settings.increase_font!
      settings.save(path).should be_true

      reasons.should be_empty
    end
  end

  it "words each kind of refusal for the footer" do
    path = "/home/me/.config/burl/settings.json"
    reason = ->(ex : Exception) { Burl::UI::Settings.refusal_reason(ex, path) }
    reason.call(File::AccessDeniedError.new("x is not writable", file: path)).should eq "settings.json is not writable"
    reason.call(IO::TimeoutError.new("another burl held the lock")).should eq "another burl holds settings.json"
    reason.call(File::Error.new("Error renaming file: Read-only file system", file: path)).should eq "read-only file system"
    reason.call(IO::Error.new("")).should eq "the write failed"
  end

  # No temporary can be made here, so the save writes the file in place,
  # as `File.write` did, rather than never saving at all.
  it "writes a writable file in place when its directory is read-only" do
    with_st_dir do |dir|
      config = File.join(dir, "config")
      Dir.mkdir_p(config)
      path = File.join(config, "settings.json")
      File.write(path, %({"font_size":12}))
      File.chmod(path, 0o644)
      File.chmod(config, 0o555)

      settings = Burl::UI::Settings.load(path)
      settings.increase_font!
      settings.save(path).should be_true

      st_font_size(path).should eq(13)
      File.info(path).permissions.value.should eq(0o644)
      st_temporaries(config).should be_empty
    end
  end

  it "removes the temporary when the write fails, and the next save writes the change" do
    with_st_dir do |dir|
      path = File.join(dir, "settings.json")
      File.write(path, %({"font_size":12}))
      before = File.read(path)
      settings = Burl::UI::Settings.load(path)
      settings.increase_font!

      Burl::UI::Settings.st_fail_write = true
      begin
        settings.save(path).should be_false
      ensure
        Burl::UI::Settings.st_fail_write = false
      end
      File.read(path).should eq(before)
      st_temporaries(dir).should be_empty

      # Nothing else changed since, so only the failed save's memory of
      # the change can make this one write it.
      settings.save(path).should be_true
      st_font_size(path).should eq(13)
    end
  end
end
