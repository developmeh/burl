require "./spec_helper"
require "../src/burl_ui/*"

# Plan 285's backlog after NEWERQUITLOSS-R1/R2 (burl-quitkeep, merged
# d74f4ce3; read off source, low): two routes the quit-keep work left
# without a spec. A recovered folder that cannot be made (a file where its
# parent should be) stands for a full disk, as in replaced_notebook_spec
# and keep_edits_spec.
class Burl::UI::App
  def qk_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def qk_step(step : String) : Nil
    run_script(step)
  end

  def qk_mode : Mode
    @mode
  end

  def qk_poll! : Nil
    notice_replaced_on_disk!
  end

  def qk_rename_text : String
    rename_text
  end

  def qk_open_remark!(row : Int32, text : String) : Nil
    begin_remark_at_row!(row)
    @remark_editor.insert_text(text)
  end

  def qk_db_path : String
    @db.path
  end

  def qk_guidance_text : String
    @guidance_editor.text
  end

  def qk_body_text : String
    @body_editor.text
  end

  def qk_type_body!(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def qk_action!(name : String) : Nil
    @actions[name].call
  end

  # Every remark draft the window holds: the open editor's and the parked.
  def qk_draft_texts : Array(String)
    texts = @remark_drafts.values
    texts << @remark_editor.text if @remark_line
    texts
  end

  def qk_park_remark! : Nil
    park_remark!
  end

  def qk_leave_drafts! : Nil
    leave_remark_drafts!
  end

  def qk_keep_failed? : Bool
    @keep_failed
  end
end

private def with_qk_app(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    recovered = File.join(dir, "recovered")
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = recovered
    path = nil
    begin
      with_test_db do |db|
        path = db.path
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Typed", "first line\nsecond line", format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.qk_select!(note.id)
        yield app, db, recovered, dir
      end
    ensure
      # A notebook moved or replaced leaves its -wal and -shm at the old
      # path, and `with_test_db` removes only the `.burl`.
      path.try { |p| {"#{p}-wal", "#{p}-shm"}.each { |f| File.delete(f) if File.exists?(f) } }
      previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
      previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
    end
  end
end

# Points the recovered folder somewhere it cannot be made, and returns the
# path that would have been made, so an example can say the write failed.
private def block_recovered(recovered : String) : String
  blocker = File.join(File.dirname(recovered), "a-file")
  File.write(blocker, "not a folder")
  ENV[Burl::UI::Recovered::DIR_ENV] = File.join(blocker, "recovered")
  File.join(blocker, "recovered")
end

private def qk_files(dir : String) : Array(String)
  Dir.exists?(dir) ? Dir.children(dir).sort.map { |name| File.join(dir, name) } : [] of String
end

private def qk_text(dir : String) : String
  qk_files(dir).map { |f| File.read(f) }.join("\n")
end

# The window's text, by the mode it is open in.
private def qk_in_window?(app, mode : Burl::UI::App::Mode, text : String) : Bool
  return false unless app.qk_mode == mode
  case mode
  when Burl::UI::App::Mode::Rename       then app.qk_rename_text == text
  when Burl::UI::App::Mode::EditGuidance then app.qk_guidance_text.includes?(text)
  else                                        app.qk_body_text.includes?(text)
  end
end

# Replaces the open notebook on disk with the recovered folder unmakeable
# (a full disk), lets the window notice, and asserts its own keep failed.
private def qk_replace_blocked(app, db, recovered) : Nil
  unmade = block_recovered(recovered)
  other = "#{db.path}.y"
  Burl::Database.create(other).close
  File.rename(other, db.path)
  app.qk_poll!
  app.replaced_on_disk?.should be_true
  File.exists?(unmade).should be_false # the fixture fired: the keep's write failed
end

# A switch to another notebook (the block) while `text` is open in `mode`
# on a replaced notebook whose keep cannot be written. The text must be
# in the window or, once the folder can be made, in a recovered file.
# With the fix the switch is refused, so the window stays on the notebook
# it had, says so, and still holds the text.
private def qk_switch_keeps(app, db, recovered, mode, text, &switch : -> Nil) : Nil
  home = app.qk_db_path
  begin
    begin
      switch.call
    rescue Burl::ReplacedRefused
      # ui.cr's frame loop survives this refusal; a spec has no frame loop.
    end
    in_window = qk_in_window?(app, mode, text)
    ENV[Burl::UI::Recovered::DIR_ENV] = recovered
    app.ready_to_quit? unless in_window
    kept = qk_text(recovered).includes?(text)
    (in_window || kept).should be_true
    app.qk_db_path.should eq(home) # refused: the window kept its notebook
    app.link_status_refusal.should eq(Burl::UI::Footer::REPLACED_ON_DISK)
  ensure
    # The switch's connection, if it switched: the leak guard counts it.
    app.close_database! unless app.qk_db_path == home
  end
end

# Plan 285 backlog, burl-quitkeep's "opening another notebook after a
# refused quit has no spec", which turned out a loss (burl-droid,
# 2026-11-20): burl-support's "safe" reading held for a dirty body, which
# `#flush_body!` refuses on a replaced file and so stops the switch. A
# rename or a guidance edit is not flushed there: the switch went ahead,
# `#reset_to!` dropped the text, and `#reset_replaced_state!` forgot the
# failed keep. Every way the window switches notebook is asked here, or
# reaches `#open_database!` (see the commit for the list).
describe "switching notebook while the open one is replaced on disk and its keep cannot be written" do
  it "keeps a rename held open, through Open (open_database!), after a refused quit" do
    with_qk_app do |app, db, recovered, dir|
      app.qk_step("rename,type:Renamed while replaced")
      qk_replace_blocked(app, db, recovered)
      app.ready_to_quit?.should be_false # the quit was refused, as designed
      second = File.join(dir, "second.burl")
      Burl::Database.create(second).close
      qk_switch_keeps(app, db, recovered, Burl::UI::App::Mode::Rename, "Renamed while replaced") { app.open_database!(second) }
    end
  end

  it "keeps a guidance edit, through Open (open_database!)" do
    with_qk_app do |app, db, recovered, dir|
      app.qk_step("edit-guidance")
      app.qk_mode.should eq(Burl::UI::App::Mode::EditGuidance)
      app.qk_step("type:GUIDE while replaced")
      qk_replace_blocked(app, db, recovered)
      second = File.join(dir, "second.burl")
      Burl::Database.create(second).close
      qk_switch_keeps(app, db, recovered, Burl::UI::App::Mode::EditGuidance, "GUIDE while replaced") { app.open_database!(second) }
    end
  end

  # The control: a dirty body was already safe, because `#flush_body!`
  # raises on a replaced file before `#reset_to!`. Green before the fix
  # except for the footer, which was not this refusal's.
  it "keeps a dirty body, through Open (open_database!)" do
    with_qk_app do |app, db, recovered, dir|
      app.qk_step("edit-body")
      app.qk_type_body!("body words while replaced ")
      qk_replace_blocked(app, db, recovered)
      second = File.join(dir, "second.burl")
      Burl::Database.create(second).close
      qk_switch_keeps(app, db, recovered, Burl::UI::App::Mode::EditBody, "body words while replaced") { app.open_database!(second) }
    end
  end

  it "keeps a rename held open, through New database (new_database!)" do
    with_qk_app do |app, db, recovered, dir|
      app.qk_step("rename,type:Renamed before New")
      qk_replace_blocked(app, db, recovered)
      fresh = File.join(dir, "fresh.burl")
      qk_switch_keeps(app, db, recovered, Burl::UI::App::Mode::Rename, "Renamed before New") { app.new_database!(fresh) }
    end
  end

  it "keeps a rename held open, through the untitled new-empty-database action" do
    with_qk_app do |app, db, recovered, _dir|
      app.qk_step("rename,type:Renamed before untitled")
      qk_replace_blocked(app, db, recovered)
      qk_switch_keeps(app, db, recovered, Burl::UI::App::Mode::Rename, "Renamed before untitled") { app.qk_action!("new-empty-database") }
    end
  end

  it "keeps a rename held open, through Save As (save_as!), and writes no copy" do
    with_qk_app do |app, db, recovered, dir|
      app.qk_step("rename,type:Renamed before Save As")
      qk_replace_blocked(app, db, recovered)
      copy = File.join(dir, "copy.burl")
      qk_switch_keeps(app, db, recovered, Burl::UI::App::Mode::Rename, "Renamed before Save As") { app.save_as!(copy) }
      File.exists?(copy).should be_false
    end
  end

  # The other side of the guard: once the keep can be written, the switch
  # goes ahead, and the text is in the recovered folder.
  it "switches once the keep can be written, with the rename in a recovered file" do
    with_qk_app do |app, db, recovered, dir|
      app.qk_step("rename,type:Renamed then kept")
      qk_replace_blocked(app, db, recovered)
      ENV[Burl::UI::Recovered::DIR_ENV] = recovered
      second = File.join(dir, "second.burl")
      Burl::Database.create(second).close
      begin
        app.open_database!(second)
        app.qk_db_path.should eq(second)
        qk_text(recovered).should contain("Renamed then kept")
      ensure
        app.close_database! if app.qk_db_path == second
      end
    end
  end
end

describe "a remark draft while the notebook is away, when its write fails (plan 285 backlog)" do
  # `#keep_remark_drafts!` skips an away notebook and leaves the draft to
  # the Away arm's own keep (`#keep_unwritten_edits!`, `why.away?`). This
  # is the draft alone: nothing else unwritten.
  it "refuses the quit once, and writes one recovered file once the folder is back" do
    with_qk_app do |app, db, recovered, _dir|
      app.qk_step("edit-body")
      app.qk_open_remark!(0, "a draft, away, disk full")
      unmade = block_recovered(recovered)
      moved = "#{db.path}.away"
      File.rename(db.path, moved)
      begin
        app.ready_to_quit?.should be_false
        File.exists?(unmade).should be_false # the fixture fired: the write failed
        app.link_status_refusal.should eq(Burl::UI::Footer::QUIT_NOT_KEPT)
        ENV[Burl::UI::Recovered::DIR_ENV] = recovered
        app.ready_to_quit?.should be_true
        files = qk_files(recovered)
        files.size.should eq(1)
        File.read(files.first).should contain("a draft, away, disk full")
      ensure
        File.rename(moved, db.path) if File.exists?(moved)
      end
    end
  end
end

# burl-support2's M1 on e502da57: a remark draft is lost on a switch when
# its write fails. `#reset_to!` calls `#leave_remark_drafts!`, which threw
# the write's answer away and cleared the drafts, and the Replaced keep
# leaves drafts to the Away arm. A switch now writes them first and is
# refused when it cannot, and a failed leave keeps them.
describe "switching notebook with a remark draft whose write fails (plan 285, M1)" do
  it "keeps an open draft, through Open, with no replacement" do
    with_qk_app do |app, db, recovered, dir|
      app.qk_step("edit-body")
      app.qk_open_remark!(0, "an open draft, disk full")
      unmade = block_recovered(recovered)
      second = File.join(dir, "second.burl")
      Burl::Database.create(second).close
      home = app.qk_db_path
      begin
        app.open_database!(second)
        File.exists?(unmade).should be_false # the fixture fired: nothing could be written
        in_window = app.qk_draft_texts.any?(&.includes?("an open draft, disk full"))
        ENV[Burl::UI::Recovered::DIR_ENV] = recovered
        app.ready_to_quit? unless in_window
        (in_window || qk_text(recovered).includes?("an open draft, disk full")).should be_true
        app.qk_db_path.should eq(home)
        app.link_status_refusal.should eq(Burl::UI::Footer::SWITCH_NOT_KEPT)
      ensure
        app.close_database! unless app.qk_db_path == home
      end
    end
  end

  it "keeps a parked draft, through Open, on a notebook replaced on disk" do
    with_qk_app do |app, db, recovered, dir|
      app.qk_step("edit-body")
      app.qk_open_remark!(1, "a parked draft, replaced")
      app.qk_park_remark!
      qk_replace_blocked(app, db, recovered)
      second = File.join(dir, "second.burl")
      Burl::Database.create(second).close
      home = app.qk_db_path
      begin
        app.open_database!(second)
        in_window = app.qk_draft_texts.any?(&.includes?("a parked draft, replaced"))
        ENV[Burl::UI::Recovered::DIR_ENV] = recovered
        app.ready_to_quit? unless in_window
        (in_window || qk_text(recovered).includes?("a parked draft, replaced")).should be_true
        app.qk_db_path.should eq(home)
      ensure
        app.close_database! unless app.qk_db_path == home
      end
    end
  end

  # The last line: a leave whose write fails keeps the drafts.
  it "keeps the drafts when the leave's own write fails" do
    with_qk_app do |app, _db, recovered, _dir|
      app.qk_step("edit-body")
      app.qk_open_remark!(0, "left with nowhere to go")
      block_recovered(recovered)
      app.qk_leave_drafts!
      app.qk_draft_texts.should contain("left with nowhere to go")
    end
  end
end

# burl-support2's point 3: in every blocked example above, the window's
# own keep at the poll had already failed, so `@keep_failed` was standing,
# and a switch that never ran the keep (the keep-skipped mutant) was still
# refused. Asked here: can a switch meet unwritten text with no failed
# keep standing? Measured: no. Once the replacement is noticed, a rename,
# the guidance box and the body editor all refuse to open
# (`#begin_rename!`, `#editor_refused?`), so a keep that landed at the
# poll leaves nothing for a later one to find but remark drafts, which
# `#refuse_switch_losing_drafts!` asks about. The keep-skipped mutant's
# blocked arm is therefore equivalent, and only the writable example
# (where the keep must run to write) kills it. This pins why.
describe "a switch with no failed keep standing (plan 285, burl-support2's point 3)" do
  it "has nothing unwritten to lose: a rename cannot be opened once the replacement is noticed" do
    with_qk_app do |app, db, recovered, dir|
      other = "#{db.path}.y"
      Burl::Database.create(other).close
      File.rename(other, db.path)
      app.qk_poll!
      app.replaced_on_disk?.should be_true
      app.qk_keep_failed?.should be_false # the fixture: no failed keep is standing
      block_recovered(recovered)
      app.qk_step("rename,type:Renamed after the poll")
      app.qk_mode.should_not eq(Burl::UI::App::Mode::Rename) # refused: nothing was typed into a title
      second = File.join(dir, "second.burl")
      Burl::Database.create(second).close
      begin
        app.open_database!(second)
        app.qk_db_path.should eq(second) # nothing to keep, so the switch goes ahead
      ensure
        app.close_database! if app.qk_db_path == second
      end
    end
  end
end
