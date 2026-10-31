require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 285, UNTITLEDOUT. `App.untitled_path` names the directory burl
# was launched from, which ui.cr records before screenshot mode's chdir
# into the shared OUT_DIR. The render scenario
# `untitled-new-after-launch` shows the harness half; these pin the
# other half, that a run with no chdir (every real launch) still gets
# its working directory.
class Burl::UI::App
  def self.spec_forget_launch_dir! : Nil
    @@launch_dir = nil
  end
end

# Starts and ends each example with nothing remembered, also when it
# fails: the class variable is process-wide in the spec binary.
private def fresh_launch_dir(&)
  Burl::UI::App.spec_forget_launch_dir!
  begin
    yield
  ensure
    Burl::UI::App.spec_forget_launch_dir!
  end
end

private def in_dir(dir : String, &)
  previous = Dir.current
  Dir.cd(dir)
  begin
    yield
  ensure
    Dir.cd(previous)
  end
end

describe "Burl::UI::App.untitled_path (plan 285, UNTITLEDOUT)" do
  it "is the working directory's untitled.burl when nothing changed directory, as on any real launch" do
    with_test_dir do |launch|
      fresh_launch_dir do
        in_dir(launch) do
          here = Dir.current
          Burl::UI::App.untitled_path.should eq(File.join(here, "untitled.burl"))
          Burl::UI::App.remember_launch_dir!
          Burl::UI::App.untitled_path.should eq(File.join(here, "untitled.burl"))
        end
      end
    end
  end

  it "stays the launch directory's after a chdir, as screenshot mode's into OUT_DIR" do
    with_test_dir do |launch|
      with_test_dir do |out_dir|
        fresh_launch_dir do
          in_dir(launch) do
            launched = Dir.current
            # The chdir ui.cr makes under BURL_UI_SCREENSHOT.
            Burl::UI::App.chdir_keeping_launch_dir!(out_dir)
            begin
              Dir.current.should_not eq(launched)
              Burl::UI::App.untitled_path.should eq(File.join(launched, "untitled.burl"))
              # Asked again after the chdir, it does not move to OUT_DIR.
              Burl::UI::App.remember_launch_dir!
              Burl::UI::App.untitled_path.should eq(File.join(launched, "untitled.burl"))
            ensure
              Dir.cd(launched)
            end
          end
        end
      end
    end
  end
end
