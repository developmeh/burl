require "./spec_helper"
require "../src/burl_ui/svg_refs"

# An SVG that names the open notebook as a picture is refused without
# reading it. `SvgRefs.classify` runs whenever a note with an SVG
# attachment opens, and reading the notebook would close a descriptor of
# it, which drops SQLite's SHARED lock (backend/spec/shared_lock_spec.cr
# carries the reason and the incident).

# The probe: this spec binary run again with `BURL_UI_SPEC_LOCK_PROBE`
# set, printing the pid that holds SQLite's SHARED region on the file, or
# 0. It has to be another process: `F_GETLK` never reports the asking
# process's own locks. `backend/spec/shared_lock_spec.cr` has the same
# probe; the two spec binaries cannot share it.
{% if flag?(:darwin) %}
  UI_SPEC_F_GETLK = 7
  UI_SPEC_F_WRLCK = 3
{% else %}
  UI_SPEC_F_GETLK = 5
  UI_SPEC_F_WRLCK = 1
{% end %}

if probe_path = ENV["BURL_UI_SPEC_LOCK_PROBE"]?
  File.open(probe_path) do |file|
    lock = LibC::Flock.new
    lock.l_type = UI_SPEC_F_WRLCK.to_i16
    lock.l_whence = IO::Seek::Set.value.to_i16
    lock.l_start = 0x40000002_i64
    lock.l_len = 510_i64
    LibC._exit(3) unless LibC.fcntl(file.fd, UI_SPEC_F_GETLK, pointerof(lock)).zero?
    STDOUT.print(lock.l_type == 2 ? 0 : lock.l_pid)
    STDOUT.flush
  end
  LibC._exit(0)
end

private def ui_lock_holder(path : String) : Int64
  output = IO::Memory.new
  status = Process.run(Process.executable_path.not_nil!,
    env: {"BURL_UI_SPEC_LOCK_PROBE" => path}, output: output, error: Process::Redirect::Inherit)
  status.success?.should be_true
  output.to_s.to_i64
end

describe "Burl::UI::SvgRefs and the open notebook" do
  it "refuses a reference to the notebook open here, and the lock stays" do
    dir = File.tempname("burl-svg-open-notebook")
    Dir.mkdir_p(dir)
    path = File.join(dir, "notes.burl")
    db = Burl::Database.create(path)
    begin
      ref = Burl::UI::SvgRefs.classify(path, dir)
      ui_lock_holder(path).should eq(Process.pid)
      ref.kind.should eq(Burl::UI::SvgRefs::Kind::Refused)
      ref.reason.should eq("the notebook open here: not copied")
    ensure
      db.close
      FileUtils.rm_rf(dir) if dir.starts_with?(Dir.tempdir)
    end
  end
end
