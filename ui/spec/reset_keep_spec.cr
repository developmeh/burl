require "./spec_helper"
require "../src/burl_ui/*"

# Plan 285's quit-keep backlog (burl-support2, via burl-coordinator; read
# off source): "`#reset_replaced_state!` clears `@keep_failed` and
# `@keep_ran` but not `@failed_entries` or `@refused_lost`", so a failed
# keep's entries could outlive a switch, and the next notebook's keep
# would write the old notebook's text into a recovered file named for the
# new one (`#keep_unwritten_edits!` merges `@failed_entries` in as its
# base).
#
# Measured on e2fd49c8c: not so. `#reset_replaced_state!` ends with
# `#forget_away_file!`, which has cleared both since ec284c1d5
# (NEWERQUITLOSS-R1/R2). Nothing named that, so this pins it. Every switch
# today goes through a guard that keeps first and refuses on a failed keep
# (`#refuse_switch_while_replaced!`), which is why the case needs a switch
# that does not ask: `rsk_switch_unasked!` takes `#open_database!`'s own
# order (begin the swap, close, reset) without its guards, which is the
# route the backlog line says would expose it.
class Burl::UI::App
  def rsk_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def rsk_step(step : String) : Nil
    run_script(step)
  end

  def rsk_poll! : Nil
    notice_replaced_on_disk!
  end

  def rsk_mode : Mode
    @mode
  end

  def rsk_db_path : String
    @db.path
  end

  def rsk_failed_entries : Array(Burl::UI::Recovered::Entry)
    @failed_entries
  end

  def rsk_refused_lost : Array(Burl::UI::Recovered::Entry)
    @refused_lost
  end

  def rsk_switch_unasked!(opened : Burl::Database) : Nil
    begin_notebook_swap!
    @db.close
    reset_to!(Burl::Notes.new(opened.db), opened)
  end
end

private def rsk_text(dir : String) : String
  Dir.exists?(dir) ? Dir.children(dir).sort.map { |name| File.read(File.join(dir, name)) }.join("\n") : ""
end

# Replaces `path` on disk with a fresh notebook, as another program would.
private def rsk_replace(path : String) : Nil
  other = "#{path}.y"
  Burl::Database.create(other).close
  File.rename(other, path)
end

describe "a failed keep does not outlive a switch to another notebook" do
  it "writes only the new notebook's text when the next one keeps" do
    previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
    with_test_dir do |dir|
      recovered = File.join(dir, "recovered")
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      paths = [] of String
      begin
        with_test_db do |db|
          paths << db.path
          notes = Burl::Notes.new(db.db)
          note = notes.create(nil, "Left", "a line", format: "markdown")
          db.save
          app = Burl::UI::App.new(notes, db)
          app.rsk_select!(note.id)

          # The left notebook: a rename held open, the notebook replaced
          # on disk, and the recovered folder unmakeable (a full disk), so
          # its keep fails and a quit is refused over it.
          app.rsk_step("rename,type:LEFT NOTEBOOK TEXT")
          blocker = File.join(dir, "a-file")
          File.write(blocker, "not a folder")
          ENV[Burl::UI::Recovered::DIR_ENV] = File.join(blocker, "recovered")
          rsk_replace(db.path)
          app.rsk_poll!
          app.replaced_on_disk?.should be_true
          app.ready_to_quit?.should be_false
          app.rsk_failed_entries.map(&.text).should contain("LEFT NOTEBOOK TEXT")
          app.rsk_refused_lost.should_not be_empty

          # The next notebook, with a note of its own, made before the
          # switch so the window's tree has it.
          second = File.join(dir, "second.burl")
          paths << second
          made = Burl::Database.create(second)
          right = Burl::Notes.new(made.db).create(nil, "Right", "b line", format: "markdown")
          made.save
          made.close

          # The switch, without the guards that would keep first.
          app.rsk_switch_unasked!(Burl::Database.open(second))
          begin
            app.rsk_db_path.should eq(second)
            app.rsk_failed_entries.should be_empty
            app.rsk_refused_lost.should be_empty

            # The new notebook keeps text of its own, with the folder back.
            # The rename is asserted open first: with no rename there is
            # nothing to keep, and "LEFT" would be absent for that reason.
            ENV[Burl::UI::Recovered::DIR_ENV] = recovered
            app.rsk_select!(right.id)
            app.rsk_step("rename,type:NEW NOTEBOOK TEXT")
            app.rsk_mode.should eq(Burl::UI::App::Mode::Rename)
            rsk_replace(second)
            app.rsk_poll!
            app.replaced_on_disk?.should be_true
            kept = rsk_text(recovered)
            kept.should contain("NEW NOTEBOOK TEXT")
            kept.should_not contain("LEFT NOTEBOOK TEXT")
          ensure
            # The switch's connection: the leak guard counts it.
            app.close_database!
          end
        end
      ensure
        # A replaced notebook leaves its -wal and -shm at the old path.
        paths.each { |p| {p, "#{p}-wal", "#{p}-shm"}.each { |f| File.delete(f) if File.exists?(f) } }
        previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
        previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
      end
    end
  end
end
