require "./spec_helper"
require "./support/app_helpers"
require "./support/key_input_stub"

# A window opened by a link to a notebook this machine does not have:
# "Get notebook..." to the linked note. The specs have no window, so they
# call what a press on the drawn button calls, give the destination, and
# press the action behind the first button, which reads Get.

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
      w.app.gn_error.to_s.should contain("they share no history")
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
        w.app.gn_error.to_s.should contain("they share no history")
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

class Burl::UI::App
  # A computer that answered the look, at `url`.
  def gn_found!(url : String, name : String) : Nil
    at = URI.parse(url)
    computer = Burl::Discovery::NotebookLook::Computer.new(name, at.host.not_nil!, at.port.not_nil!.to_u16, "", met: false)
    @link_search.try(&.found = Burl::Discovery::NotebookLook::Found.new(true, [computer]))
  end

  # What a press on "Get notebook..." or on a computer's row calls.
  def gn_ask!(url : String) : Nil
    ask_where_to_get!(url)
  end

  def gn_recent!(path : String) : Nil
    @settings.record_recent!(path)
  end

  def gn_picking? : Bool
    @mode.file_browser? && @browse_purpose.get_notebook?
  end

  def gn_title : String
    browse_title
  end

  def gn_label : String
    browse_confirm_label
  end

  def gn_picker_line : String
    browse_hint
  end

  def gn_name!(name : String) : Nil
    @browse_name_field.set(name)
  end

  def gn_serve_panel? : Bool
    @mode.serve?
  end

  # A row of the empty window as the last frame drew it.
  def gn_drawn!(x : Int32, y : Int32, w : Int32, h : Int32, url : String?) : Nil
    @link_search_hits << {x, y, w, h, url}
  end

  # Where a press of the real mouse goes while the tree has the keys.
  def gn_press_route(x : Int32, y : Int32) : Burl::UI::PressRoute::TreePress
    tree_press_route(x, y, true, false)
  end

  def gn_pull_url : String
    @pull_url_field.text
  end
end

# `gn_world`, with a notebook last open in `folder` and home answering the
# look, before anything is pressed.
private def gn_picking(name : String = "research on studio-mac", &)
  gn_world do |w|
    last = File.join(w.folder, "other.burl")
    Burl::Database.create(last).close
    w.app.gn_recent!(last)
    w.app.spec_actions["escape"].call
    w.app.gn_found!(w.url, name)
    w.app.gn_ask!(w.url)
    yield w
  end
end

describe "the press on Get notebook" do
  # No note is open in the empty window, so a press outside the tree would
  # otherwise go to the tree, which takes no press out there. Everything the
  # window offers is in the one list its drawing fills: a computer's row, the
  # button under one computer, and the button under none.
  it "takes a real press on each thing the empty window offers" do
    gn_world do |w|
      w.app.spec_actions["escape"].call
      w.app.gn_found!(w.url, "research on studio-mac")
      {"a row" => {510, 352, 420, 58, w.url}, "Get notebook" => {650, 425, 140, 26, w.url},
       "look again" => {650, 500, 140, 26, nil.as(String?)}}.each do |what, (x, y, width, height, url)|
        route = -> { w.app.gn_press_route(x + width // 2, y + height // 2) }
        {what, route.call == Burl::UI::PressRoute::TreePress::ClickFooter}.should eq({what, false})
        w.app.gn_drawn!(x, y, width, height, url)
        {what, route.call}.should eq({what, Burl::UI::PressRoute::TreePress::ClickFooter})
      end
    end
  end

  it "asks where with burl's picker, the name filled in, beside the notebook last open" do
    gn_picking do |w|
      w.app.gn_picking?.should be_true
      w.app.gn_title.should eq("Get notebook")
      w.app.gn_label.should eq("Get notebook")
      w.app.gn_picker_line.should eq("gets the whole notebook from studio-mac")
      w.app.destination_path.should eq(File.join(w.folder, "research.burl"))
      gn_files(w.folder).reject(&.starts_with?("other.burl")).should eq([] of String)
    end
  end

  it "saves there after the code, and opens the notebook at the linked note" do
    gn_picking do |w|
      w.app.spec_actions["browse-confirm"].call
      w.app.gn_picking?.should be_false
      w.app.gn_serve_panel?.should be_true
      w.app.gn_pull_url.should eq(w.url)
      File.exists?(File.join(w.folder, "research.burl")).should be_false
      w.app.gn_code!(w.code)
      w.app.spec_actions["pull-check"].call
      w.app.gn_finish!
      w.app.gn_error.should be_nil
      w.app.db.path.should eq(File.join(w.folder, "research.burl"))
      w.app.gn_note_id.should eq(w.note_id)
    end
  end

  it "offers the next free name where the notebook's is taken" do
    gn_world do |w|
      File.write(File.join(w.folder, "research.burl"), "mine")
      last = File.join(w.folder, "other.burl")
      Burl::Database.create(last).close
      w.app.gn_recent!(last)
      w.app.spec_actions["escape"].call
      w.app.gn_found!(w.url, "research on studio-mac")
      w.app.gn_ask!(w.url)
      w.app.destination_path.should eq(File.join(w.folder, "research-2.burl"))
      File.read(File.join(w.folder, "research.burl")).should eq("mine")
    end
  end

  it "writes over nothing when a name that is there is typed" do
    gn_picking do |w|
      dest = File.join(w.folder, "research.burl")
      File.write(dest, "mine")
      w.app.gn_name!("research")
      w.app.gn_picker_line.should eq("research.burl is already there. Choose another name.")
      w.app.spec_actions["browse-confirm"].call
      w.app.gn_picking?.should be_true
      File.read(dest).should eq("mine")
      w.app.gn_serve_panel?.should be_false
    end
  end

  it "gets nothing when the picker is cancelled" do
    gn_picking do |w|
      w.app.spec_actions["escape"].call
      w.app.gn_picking?.should be_false
      w.app.gn_serve_panel?.should be_false
      w.app.db.in_memory?.should be_true
      gn_files(w.folder).reject(&.starts_with?("other.burl")).should eq([] of String)
    end
  end
end

class Burl::UI::App
  def gn_intro : String
    serve_intro
  end

  def gn_url!(url : String) : Nil
    @pull_url_field.set(url)
  end

  def gn_url_focus! : Nil
    pull_focus_clicked!("url")
  end

  def gn_paired! : Nil
    @get_needs_code = false
  end

  # One frame of the Serve panel's keys with `chord` going down.
  def gn_key!(chord : String) : Nil
    keys, held = km_chord(chord)
    @key_input = KmStubInput.new(keys, held)
    update_serve
    @key_input = nil
  end
end

private GN_LINE = "To get \"research\", press Show a code on \"studio-mac\", " \
                  "type that code here and press Get."
private GN_ORDINARY = "Starts a server other machines on this network can fetch " \
                      "a copy of this database from."

describe "the code step of Get notebook" do
  it "says what to do on the computer named, only while getting the notebook" do
    gn_picking do |w|
      w.app.spec_actions["browse-confirm"].call
      w.app.gn_intro.should eq(GN_LINE)
      w.app.gn_url!("http://127.0.0.1:9")
      w.app.gn_intro.should eq(GN_ORDINARY)
      w.app.gn_url!(w.url)
      w.app.spec_actions["escape"].call
      w.app.spec_actions["serve"].call
      w.app.gn_intro.should eq(GN_ORDINARY)
    end
  end

  it "keeps the ordinary words where no code is wanted" do
    gn_picking do |w|
      w.app.spec_actions["browse-confirm"].call
      w.app.gn_paired!
      w.app.gn_intro.should eq(GN_ORDINARY)
    end
  end

  it "presses Pull with Enter in the code field" do
    gn_picking do |w|
      w.app.spec_actions["browse-confirm"].call
      w.app.gn_code!(w.code)
      w.app.gn_key!("Enter")
      w.app.gn_finish!
      w.app.gn_error.should be_nil
      w.app.db.path.should eq(File.join(w.folder, "research.burl"))
    end
  end

  it "does nothing with Enter in the address field" do
    gn_picking do |w|
      w.app.spec_actions["browse-confirm"].call
      w.app.gn_code!(w.code)
      w.app.gn_url_focus!
      w.app.gn_key!("Enter")
      w.app.gn_finish!
      w.app.gn_error.should be_nil
      w.app.db.in_memory?.should be_true
      File.exists?(File.join(w.folder, "research.burl")).should be_false
    end
  end
end

describe "the name offered for a notebook another computer names" do
  it "is a bare file name, whatever was stated" do
    {"research"           => "research",
     "research.burl"      => "research",
     "../../.ssh/config"  => "ssh-config",
     "/etc/passwd"        => "etc-passwd",
     "a\\b\u0000c\nd"     => "a-b-c-d",
     "  .. "              => "notebook",
     ""                   => "notebook",
     "field notes (2026)" => "field notes (2026)",
     "n" * 200            => "n" * 64}.each do |stated, offered|
      Burl::UI::App.bare_file_stem(stated).should eq(offered)
    end
  end
end

describe "the names in the code step's sentence" do
  it "are the ones the list row shows, a quotation mark and all" do
    gn_picking(%(the "old" plan on studio-mac)) do |w|
      w.app.spec_actions["browse-confirm"].call
      w.app.gn_intro.should eq("To get \"the \"old\" plan\", press Show a code on \"studio-mac\", " \
                               "type that code here and press Get.")
    end
  end

  it "never hold a line break, since such a name is not listed" do
    expect_raises(Burl::Discovery::Refused) do
      Burl::Discovery::Advert.legible!("research\non studio-mac")
    end
  end

  it "stand whole when very long, with the instruction after them" do
    name = "n" * 49 # with " on studio-mac", the 63 bytes a name may have
    gn_picking("#{name} on studio-mac") do |w|
      w.app.spec_actions["browse-confirm"].call
      line = w.app.gn_intro
      line.should eq("To get \"#{name}\", press Show a code on \"studio-mac\", " \
                     "type that code here and press Get.")
      lines = Burl::UI::App.serve_intro_wrap(line, 240, true) { |s| s.size * 12 }
      lines.all? { |drawn| drawn.size * 12 <= 240 }.should be_true
      lines.join.delete(' ').should eq(line.delete(' '))
    end
  end
end
