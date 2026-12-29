require "./spec_helper"
require "./support/app_helpers"

# Get notebook from any computer that serves one (REVIEW 2026-12-27,
# note 3100, and the File menu row of note 3106). The specs have no
# window, so they call what a press calls.

class Burl::UI::App
  def ga_code!(code : String) : Nil
    @pull_code_field.set(code)
  end

  def ga_url! : String
    @pull_url_field.text
  end

  def ga_type_url!(url : String) : Nil
    @pull_url_field.set(url)
  end

  def ga_error : String?
    @pull_error
  end

  def ga_stage : String
    @pull_stage
  end

  def ga_name : String
    @browse_name_field.text
  end

  def ga_intro : String
    serve_intro
  end

  def ga_unpaired_words! : Nil
    @get_needs_code = true
  end

  def ga_finish! : Nil
    deadline = Time.monotonic + 30.seconds
    while @pull_stage == "fetching" && !@pull_done
      raise "the fetch never finished" if Time.monotonic > deadline
      sleep 5.milliseconds
    end
    pull_handoff?
  end
end

private record GaWorld, app : Burl::UI::App, url : String, code : String,
  folder : String, config : String, local : String

# Home serving a notebook, and a window with `open` in it: another
# notebook, home's own copy, or none.
private def ga_world(open : Symbol, &)
  base = File.tempname("burl-get-any")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = config = File.join(base, "config")
  folder = File.join(base, "notes")
  Dir.mkdir(folder)
  local = File.join(folder, "work.burl")
  begin
    with_test_db do |home|
      Burl::Notes.new(home.db).create(nil, "Theirs", body: "their note")
      home.save
      home.save_copy_to(local) if open == :same
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(home, gate, log: nil)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      db = case open
           when :none then Burl::Database.in_memory(Burl::UI::App.untitled_path)
           when :same then Burl::Database.open(local)
           else            Burl::Database.create(local)
           end
      begin
        Burl::Notes.new(db.db).create(nil, "Mine", body: "my note") if open == :other
        app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
        yield GaWorld.new(app, host.base_url, gate.code, folder, config, local)
        app.db.close unless app.db.same?(db)
      ensure
        db.close
        host.close
      end
    end
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(base)
  end
end

# The press on "Get notebook...", the file chosen, the code typed.
private def ga_ready(w : GaWorld, stated = "research on nixos") : String
  dest = File.join(w.folder, "research.burl")
  w.app.get_from!(w.url, stated)
  w.app.spec_actions["escape"].call
  w.app.get_notebook_into!(w.url, dest).should be_nil
  w.app.ga_code!(w.code)
  dest
end

describe "Get notebook from a computer's row" do
  it "offers the name the computer states for its notebook" do
    ga_world(:other) do |w|
      w.app.get_from!(w.url, "research on nixos")
      w.app.ga_name.should eq("research")
    end
  end

  it "says what to press, and the first button reads Get" do
    ga_world(:other) do |w|
      w.app.pull_button_label.should eq("Pull")
      ga_ready(w)
      w.app.ga_unpaired_words!
      w.app.ga_intro.should eq("To get \"research\", press Show a code on \"nixos\", " \
                               "type that code here and press Get.")
      w.app.ga_url!.should eq(w.url)
      w.app.pull_button_label.should eq("Get")
    end
  end

  it "fetches the whole notebook with another one open, and opens it" do
    ga_world(:other) do |w|
      dest = ga_ready(w)
      w.app.spec_actions["pull-check"].call
      w.app.ga_finish!
      w.app.ga_error.should be_nil
      w.app.db.path.should eq(dest)
      Burl::Database.open(w.local).tap do |mine|
        mine.db.query_one("SELECT count(*) FROM notes", as: Int64).should eq(1)
        mine.close
      end
    end
  end

  it "stops after the code when it is the notebook open here, having fetched nothing" do
    ga_world(:same) do |w|
      dest = ga_ready(w)
      w.app.spec_actions["pull-check"].call
      w.app.ga_stage.should eq("second")
      w.app.get_second_copy_line.should eq("work is open here. This gets a second copy of it.")
      Dir.children(w.folder).count(&.starts_with?("research")).should eq(0)
      w.app.spec_actions["get-second"].call
      w.app.ga_finish!
      w.app.db.path.should eq(dest)
    end
  end

  it "fetches nothing when that is cancelled" do
    ga_world(:same) do |w|
      ga_ready(w)
      w.app.spec_actions["pull-check"].call
      w.app.spec_actions["get-cancel"].call
      w.app.get_second_copy_line.should be_nil
      w.app.db.path.should eq(w.local)
      Dir.children(w.folder).count(&.starts_with?("research")).should eq(0)
    end
  end
end

describe "the offer to pair after Get notebook" do
  it "names the file and the computer, and Not now closes it" do
    ga_world(:none) do |w|
      ga_ready(w)
      w.app.spec_actions["pull-check"].call
      w.app.ga_finish!
      w.app.get_pair_offer.should eq("Got research.burl from nixos. " \
                                     "Pair with nixos, so that no code is needed next time?")
      w.app.spec_actions["get-pair-not-now"].call
      w.app.get_pair_offer.should be_nil
    end
  end

  it "opens the Serve panel with the address filled for Pair..." do
    ga_world(:none) do |w|
      ga_ready(w)
      w.app.spec_actions["pull-check"].call
      w.app.ga_finish!
      w.app.spec_actions["get-pair"].call
      w.app.ga_url!.should eq(w.url)
      w.app.get_pair_offer.should be_nil
    end
  end
end

describe "Pull between notebooks with no shared history" do
  it "says so in plain words and names Get notebook" do
    ga_world(:other) do |w|
      w.app.spec_actions["serve"].call
      w.app.ga_type_url!(w.url)
      w.app.ga_code!(w.code)
      w.app.spec_actions["pull-check"].call
      w.app.ga_error.should eq("Pull cannot join this notebook and theirs: they share no history. " \
                               "Nothing was fetched. Get notebook saves theirs as a file of its own.")
    end
  end
end

describe "Get notebook from a typed address" do
  it "is offered once the field holds an address" do
    ga_world(:other) do |w|
      w.app.spec_actions["serve"].call
      w.app.get_address_offered?.should be_false
      w.app.ga_type_url!("192.168.1.90")
      w.app.get_address_offered?.should be_true
      w.app.ga_type_url!(w.url)
      w.app.spec_actions["get-from-address"].call
      w.app.ga_name.should eq("notebook")
    end
  end
end

describe "the open here mark on a row" do
  it "is for the address and computer this notebook has synced with, from this computer's own record" do
    ga_world(:other) do |w|
      w.app.disc_open_here?("http://10.0.0.5:7373", "v2:theirs").should be_false
      Burl::Serve::SyncRecord.new.used!(w.local, "v2:theirs", "nixos", "http://10.0.0.5:7373")
      w.app.disc_open_here?("http://10.0.0.5:7373", "v2:theirs").should be_true
      w.app.disc_open_here?("http://10.0.0.5:7373", "v2:another").should be_false
      w.app.disc_open_here?("http://10.0.0.6:7373", "v2:theirs").should be_false
    end
  end
end

describe "the empty page's button" do
  it "starts no listing until it is pressed" do
    ga_world(:none) do |w|
      w.app.disc_source.should be_nil
      w.app.spec_actions["empty-get"].call
      w.app.disc_source.should_not be_nil
      w.app.spec_actions["escape"].call
      w.app.disc_source.should be_nil
    end
  end

  it "is the File menu's Get notebook too, with a notebook open" do
    ga_world(:other) do |w|
      w.app.spec_actions["get-list"].call
      w.app.disc_source.should_not be_nil
      w.app.spec_actions["escape"].call
      w.app.disc_source.should be_nil
    end
  end
end
