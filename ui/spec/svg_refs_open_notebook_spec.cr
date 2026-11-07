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
# probe; the two spec binaries cannot share it. The probe and its fcntl
# constants are in spec/support/child_modes.cr.

private def ui_lock_holder(path : String) : Int64
  output = IO::Memory.new
  status = Process.run(Process.executable_path.not_nil!,
    env: {"BURL_UI_SPEC_MODE" => "lock_probe", "BURL_UI_SPEC_LOCK_PROBE" => path}, output: output, error: Process::Redirect::Inherit)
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
