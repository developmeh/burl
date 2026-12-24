require "./spec_helper"
require "./support/app_helpers"

# A window opened by a link to a notebook this machine does not have:
# "Get notebook..." to the linked note. The specs have no window, so they
# call what a press on the drawn button calls, give the destination, and
# press Pull's own action.

class Burl::UI::App
  def gn_press!(url : String) : Nil
    get_linked_notebook!(url)
  end

  def gn_code!(code : String) : Nil
    @pull_code_field.set(code)
  end

  def gn_error : String?
    @pull_error
  end

  def gn_merge_preview? : Bool
    @mode.merge_preview?
  end

  def gn_note_id : Int64?
    @body_note_id
  end

  # Waits for the fetch's fiber, then runs the frame loop's handoff.
  def gn_finish! : Nil
    deadline = Time.monotonic + 30.seconds
    while @pull_stage == "fetching" && !@pull_done
      raise "the fetch never finished" if Time.monotonic > deadline
      sleep 5.milliseconds
    end
    pull_handoff?
  end
end

private record GnWorld, app : Burl::UI::App, url : String, code : String,
  note_id : Int64, folder : String

# Home serving one linked note, and an empty window opened by the link to
# it. `hint` is the eight characters the link names, home's own unless given.
private def gn_world(hint : String? = nil, &)
  base = File.tempname("burl-get-notebook")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = File.join(base, "config")
  folder = File.join(base, "notes")
  Dir.mkdir(folder)
  begin
    with_test_db do |home|
      note = Burl::Notes.new(home.db).create(nil, "Linked", body: "the linked note")
      guidance = Burl::Guidance.new(home.db)
      guidance.set(note.id, ["Ask first."])
      guidance.accept!(note.id)
      home.save
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(home, gate, log: nil)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      db = Burl::Database.in_memory(Burl::UI::App.untitled_path)
      begin
        app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
        sid = home.db.query_one("SELECT stable_id FROM notes WHERE id = ?", note.id, as: String)
        named = hint || Burl::Identity::Link.notebook_of(home.db).not_nil![0, 8]
        app.notebook_look = ->(_h : String) do
          Burl::Discovery::NotebookLook::Found.new(true, [] of Burl::Discovery::NotebookLook::Computer)
        end
        app.arrive_unheld_note_link!("burl://note/#{sid}#{named}")
        app.gn_press!(host.base_url)
        yield GnWorld.new(app, host.base_url, gate.code, note.id, folder)
        app.db.close unless app.db.same?(db)
      ensure
        db.close
        host.close
      end
    end
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    File.chmod(folder, 0o700) if Dir.exists?(folder)
    FileUtils.rm_rf(base)
  end
end

# Every name under `folder`, hidden ones too.
private def gn_files(folder : String) : Array(String)
  Dir.glob(File.join(folder, "**/*"), match: File::MatchOptions::DotFiles)
    .map(&.lchop("#{folder}/")).sort!
end

describe "getting a linked notebook" do
  # Predicted: the code typed and Pull pressed, the whole notebook lands at
  # the path given and the window shows it at the linked note.
  it "fetches to the given path, opens it and goes to the linked note" do
    gn_world do |w|
      dest = File.join(w.folder, "research.burl")
      w.app.get_notebook_into!(w.url, dest).should be_nil
      File.exists?(dest).should be_false
      w.app.gn_code!(w.code)
      w.app.spec_actions["pull-check"].call
      w.app.gn_finish!
      w.app.gn_error.should be_nil
      w.app.db.path.should eq(dest)
      w.app.db.in_memory?.should be_false
      w.app.gn_note_id.should eq(w.note_id)
      # Accepted where it came from, and waiting for a press here.
      guidance = Burl::Guidance.new(w.app.db.db)
      guidance.stored_lines(w.note_id).should eq(["Ask first."])
      guidance.cascade(w.note_id).complete?.should be_false
      gn_files(w.folder).reject(&.starts_with?("research.burl")).should eq([] of String)
    end
  end

  it "says a file is already there, before any code, and leaves it alone" do
    gn_world do |w|
      dest = File.join(w.folder, "research.burl")
      File.write(dest, "mine")
      w.app.get_notebook_into!(w.url, dest)
        .should eq("research.burl is already there. Choose another name.")
      File.read(dest).should eq("mine")
    end
  end

  it "says a folder cannot be written, before any code" do
    gn_world do |w|
      File.chmod(w.folder, 0o500)
      w.app.get_notebook_into!(w.url, File.join(w.folder, "research.burl"))
        .should eq("burl cannot write in this folder. Choose another one.")
    end
  end

  it "keeps no file when the computer serves another notebook than the link names" do
    gn_world(hint: "0badc0de") do |w|
      dest = File.join(w.folder, "research.burl")
      w.app.get_notebook_into!(w.url, dest).should be_nil
      w.app.gn_code!(w.code)
      w.app.spec_actions["pull-check"].call
      w.app.gn_finish!
      w.app.gn_error.should_not be_nil
      w.app.db.in_memory?.should be_true
      gn_files(w.folder).should eq([] of String)
    end
  end

  # A fetch that fails after the code was taken: a file has appeared at the
  # path since it was chosen.
  it "keeps no part of a notebook when the fetch fails, and leaves that file" do
    gn_world do |w|
      dest = File.join(w.folder, "research.burl")
      w.app.get_notebook_into!(w.url, dest).should be_nil
      part = Burl::Serve::Client.partial_path(dest)
      Dir.mkdir(File.dirname(part), 0o700)
      File.write(part, "half a notebook")
      File.write(dest, "mine")
      w.app.gn_code!(w.code)
      w.app.spec_actions["pull-check"].call
      w.app.gn_finish!
      w.app.gn_error.should_not be_nil
      File.read(dest).should eq("mine")
      File.exists?(part).should be_false
    end
  end

  # Predicted: the panel opened afresh, Pull is the ordinary one, which an
  # empty window cannot make.
  it "is an ordinary pull again once the panel is opened afresh" do
    gn_world do |w|
      dest = File.join(w.folder, "research.burl")
      w.app.get_notebook_into!(w.url, dest).should be_nil
      w.app.spec_actions["escape"].call
      w.app.spec_actions["serve"].call
      w.app.gn_code!(w.code)
      w.app.spec_actions["pull-check"].call
      w.app.gn_finish!
      w.app.gn_error.to_s.should contain("no shared root")
      gn_files(w.folder).should eq([] of String)
    end
  end

  it "is an ordinary pull again once a notebook is opened" do
    gn_world do |w|
      dest = File.join(w.folder, "research.burl")
      w.app.get_notebook_into!(w.url, dest).should be_nil
      with_test_dir do |dir|
        other = File.join(dir, "other.burl")
        w.app.db.publish_snapshot_to(other)
        w.app.open_database!(other)
        w.app.gn_code!(w.code)
        w.app.spec_actions["pull-check"].call
        w.app.gn_finish!
        w.app.gn_error.to_s.should contain("no shared root")
        gn_files(w.folder).should eq([] of String)
      end
    end
  end

  # The file was asked for, so it is kept; another notebook's window is not
  # the place to show it.
  it "keeps the file and shows no preview when a notebook is opened mid-fetch" do
    gn_world do |w|
      dest = File.join(w.folder, "research.burl")
      w.app.get_notebook_into!(w.url, dest).should be_nil
      w.app.gn_code!(w.code)
      with_test_dir do |dir|
        other = File.join(dir, "other.burl")
        w.app.db.publish_snapshot_to(other)
        w.app.spec_actions["pull-check"].call
        w.app.open_database!(other)
        w.app.gn_finish!
        w.app.db.path.should eq(other)
        w.app.gn_merge_preview?.should be_false
        File.exists?(dest).should be_true
        w.app.spec_status.should eq("Got research.burl.")
      end
    end
  end
end
