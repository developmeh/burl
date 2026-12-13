require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

class Burl::UI::App
  def scs_code_line(gate : Burl::Serve::Gate) : String
    serve_code_line(gate)
  end

  # A host on a free loopback port, as `serve_close_spec.cr`'s `sc_serve!`
  # builds one, and the footer's serving line for it.
  def scs_serve! : Burl::Serve::Gate
    host = Burl::Serve::Host.new(@db, log: nil)
    host.bind("127.0.0.1", 0)
    @serve_host = host
    host.gate
  end

  def scs_footer : String?
    serving_status_text
  end

  def scs_stop! : Nil
    stop_serving!
  end
end

# Plan 279 S3 (#449), Paul's ruling 2026-11-20: under `BURL_UI_CLOCK` the
# Serve panel draws a placeholder code, and nowhere else. The render
# harness sets the variable and photographs the placeholder
# (`serve-panel-running`); this is the other half, the one no golden can
# hold: with the variable unset, as in every real run, the panel draws the
# gate's real code and countdown.
describe "the Serve panel's code line" do
  it "draws the gate's real code and countdown when nothing pins the clock" do
    Burl::UI::App::CLOCK_OVERRIDE.should be_nil
    previous = ENV["BURL_UI_SETTINGS"]?
    with_test_dir do |dir|
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        with_test_db do |db|
          app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
          gate = Burl::Serve::Gate.new
          # Read either side of the line, so a code that rotates while
          # the line is drawn still matches one of them.
          before = gate.code
          line = app.scs_code_line(gate)
          after = gate.code
          line.should_not eq(Burl::UI::App::SERVE_CODE_PLACEHOLDER)
          line.should_not contain("#")
          code = line[/\Acode (\d{6})  \(\d+s\)\z/, 1]
          [before, after].should contain(code)
        end
      ensure
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end

  # The footer's serving line draws the code by a path of its own, and the
  # first golden of the running half photographed a real one there: "code
  # 673827 (18s)" beside the panel's placeholder. So the footer holds the
  # same rule, and this is its other half.
  it "draws the gate's real code in the footer's serving line when nothing pins the clock" do
    Burl::UI::App::CLOCK_OVERRIDE.should be_nil
    previous = ENV["BURL_UI_SETTINGS"]?
    with_test_dir do |dir|
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        with_test_db do |db|
          app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
          gate = app.scs_serve!
          begin
            before = gate.code
            line = app.scs_footer.not_nil!
            after = gate.code
            line.should_not contain("#")
            code = line[/code (\d{6}) \(\d+s\)/, 1]
            [before, after].should contain(code)
          ensure
            app.scs_stop!
          end
        end
      ensure
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end

  it "keeps the placeholder in the line's own shape, so the golden lays it out as a real code" do
    Burl::UI::App::SERVE_CODE_PLACEHOLDER.should match(/\Acode #{"#" * 6}  \(\d+s\)\z/)
  end
end

# REVIEW 2558 item 5 (Paul: "Home's own words, in place of host words"):
# the running panel shows this machine's own five words, the ones its
# pairing request box labels THIS MACHINE, and none when identity is off,
# since nothing can pair with it then. `serve-panel-running`'s rules hold
# the words drawn for the harness root; this holds the fallback and the
# absence, which no golden draws.
describe "the Serve panel's words line" do
  it "spells this machine's root as its five words, the short fingerprint when Words cannot read it, and nothing with identity off" do
    previous = ENV["BURL_UI_SETTINGS"]?
    with_test_dir do |dir|
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        with_test_db do |db|
          app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
          fp = "SHA256:wYod2nshfFPrQm1RfatsNJz4Yh03zk81lmPCFT1y69w"
          root = Burl::Identity::Root.new(fp, Bytes.new(32), "nixos", "")
          app.serve_words_line(root).should eq("this machine's words  screen . extend . isolate . wagon . blind")
          short = Burl::Identity::Root.new("SHA256:short", Bytes.new(32), "nixos", "")
          app.serve_words_line(short).should eq("this machine's words  #{app.short_fingerprint("SHA256:short")}")
          app.serve_words_line(nil).should be_nil
        end
      ensure
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end
end
