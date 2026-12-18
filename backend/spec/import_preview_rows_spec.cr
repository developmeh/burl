require "./spec_helper"
require "../src/burl/mcp"
require "../src/burl/cli"

# Plan 280, BUG PREVIEWGAPS, and the fork line (Paul, 2026-12-13): the
# import preview names every change the import makes.
#
# Three kinds of change arrived with no row: a note's guidance, a remark,
# and a note made read-only by an archive. Each now has a row in the notes
# list, one per note, with no text: `guidance`, `remark`, `archived`.
#
# A fork's preview said "the N notes outside the fork are not touched"
# whatever the import did. It still says so when that is true. When the
# import creates, moves or changes a note outside the fork, the line counts
# what it does there, and those rows are marked `outside` so every surface
# lists them under the heading "outside the fork".

private def ipr_titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |note| note.title == title }
end

private def ipr_first_line(db : Burl::Database, note_id : Int64) : String
  db.db.query_one("SELECT stable_id FROM blocks WHERE note_id = ? ORDER BY ordinal LIMIT 1", note_id, as: String)
end

private def ipr_change(path : String, &) : Nil
  db = Burl::Database.open(path)
  begin
    yield db, Burl::Notes.new(db.db)
  ensure
    db.save
    db.close
  end
end

# Home: Project with Child under it, and two notes beside it. The fork is
# of Project, so it carries Project and Child and leaves two outside.
private def ipr_fork(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    project = notes.create(nil, "Project", body: "project one\nproject two")
    notes.create(project.id, "Child", body: "child one")
    notes.create(nil, "Outside", body: "outside one\noutside two")
    notes.create(nil, "Beside", body: "beside one")
    home.save
    with_scratch_path do |fork_path|
      Burl::Fork.write!(home, project.id, fork_path)
      yield home, fork_path
    end
  end
end

# A note in the fork's file under the id home's "Outside" has, as a file
# that held a copy of that note would carry it.
private def ipr_holds_outside(home : Burl::Database, fork : Burl::Database, notes : Burl::Notes,
                              title : String, body : String) : Burl::Note
  made = notes.create(nil, title, body: body)
  fork.db.exec "UPDATE notes SET stable_id = ? WHERE id = ?", ipr_titled(home, "Outside").stable_id, made.id
  fork.merkle.rebuild!
  ipr_titled(fork, title)
end

# Home with a folder, published as a whole copy.
private def ipr_copy(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    alpha = notes.create(nil, "Alpha", body: "alpha one")
    notes.create(nil, "Beta", body: "beta one")
    folder = notes.create(nil, "Folder", body: "folder one")
    notes.create(folder.id, "Kept", body: "kept one")
    Burl::Guidance.new(home.db).set(alpha.id, ["rule one"])
    home.save
    with_scratch_path do |copy_path|
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  end
end

private def ipr_rows(report : Burl::Import::Report) : Array({String, String, Bool})
  report.notes.map { |row| {row.kind, row.title, row.outside} }
end

private def ipr_printed(home : Burl::Database, path : String, report : Burl::Import::Report) : String
  printed = IO::Memory.new
  Burl::CLI.render_report(report, home.path, path, printed)
  printed.to_s
end

describe "the import preview names every change (plan 280, PREVIEWGAPS)" do
  describe "a fork" do
    it "says the notes outside are not touched when none is" do
      ipr_fork do |home, fork_path|
        ipr_change(fork_path) { |fork, notes| notes.rename(ipr_titled(fork, "Project").id, "Project renamed") }
        report = home.import_report(fork_path)
        report.fork.not_nil!.outside_line.should eq("the 2 notes outside the fork are not touched")
        report.notes.none?(&.outside).should be_true
        report.blocks.none?(&.outside).should be_true
        ipr_printed(home, fork_path, report).should_not contain("outside the fork\n")
      end
    end

    it "counts a note made at the fork's top level and a carried note moved out, and marks their rows" do
      ipr_fork do |home, fork_path|
        ipr_change(fork_path) do |fork, notes|
          notes.create(nil, "New top", body: "made at the top")
          notes.create(ipr_titled(fork, "Project").id, "New under", body: "made under Project")
          notes.move(ipr_titled(fork, "Child").id, nil, notes.next_sort_key(nil))
        end
        report = home.import_report(fork_path)
        report.fork.not_nil!.outside_line.should eq("outside the fork: 1 note created, 1 note moved")
        rows = ipr_rows(report)
        rows.should contain({"created", "New top", true})
        rows.should contain({"created", "New under", false})
        rows.should contain({"moved", "Child", true})
      end
    end

    it "counts lines added to a note outside the fork and a conflict there" do
      ipr_fork do |home, fork_path|
        ipr_change(fork_path) do |fork, notes|
          ipr_holds_outside(home, fork, notes, "Renamed in the fork", "added one\nadded two")
        end
        report = home.import_report(fork_path)
        report.fork.not_nil!.outside_line.should eq("outside the fork: 2 lines added, 1 conflict")
        outside = ipr_titled(home, "Outside").stable_id
        there = report.blocks.select { |row| row.note_stable_id == outside }
        there.map(&.kind).sort!.should eq(["added", "added", "conflict"])
        there.all?(&.outside).should be_true
      end
    end

    it "orders the count line: created, moved, lines added, conflicts, notes changed" do
      ipr_fork do |home, fork_path|
        ipr_change(fork_path) do |fork, notes|
          notes.create(nil, "New top", body: "made at the top")
          notes.move(ipr_titled(fork, "Child").id, nil, notes.next_sort_key(nil))
          held = ipr_holds_outside(home, fork, notes, "Renamed in the fork", "added one\nadded two")
          Burl::Guidance.new(fork.db).set(held.id, ["a rule from the fork"])
        end
        report = home.import_report(fork_path)
        report.fork.not_nil!.outside_line
          .should eq("outside the fork: 1 note created, 1 note moved, 2 lines added, 1 conflict, 1 note changed")
      end
    end

    it "lists the outside rows first, under their heading, before the fork's own, in burl-backend report" do
      ipr_fork do |home, fork_path|
        ipr_change(fork_path) do |fork, notes|
          notes.rename(ipr_titled(fork, "Project").id, "Project renamed")
          notes.create(nil, "New top", body: "made at the top")
        end
        printed = ipr_printed(home, fork_path, home.import_report(fork_path))
        printed.should contain("outside the fork: 1 note created")
        printed.should_not contain("are not touched")
        heading = printed.index!("\noutside the fork\n")
        printed.index!("New top").should be > heading
        inside = printed.index!("\nnotes\n")
        printed.index!("New top").should be < inside
        printed.index!("Project renamed").should be > inside
      end
    end

    it "gives burl_merge_report the same line and marks its rows" do
      ipr_fork do |home, fork_path|
        ipr_change(fork_path) { |_fork, notes| notes.create(nil, "New top", body: "made at the top") }
        tools = Burl::MCP::Tools.new(Burl::Notes.new(home.db), home)
        json = JSON.parse(tools.call("burl_merge_report", JSON.parse(%({"path":#{fork_path.to_json}}))))
        json["fork"]["outside"].as_s.should eq("outside the fork: 1 note created")
        row = json["notes"].as_a.find! { |each| each["title"].as_s == "New top" }
        row["outside"].as_bool.should be_true
      end
    end

    it "rows a carried note's guidance inside, and an outside note's guidance outside" do
      ipr_fork do |home, fork_path|
        ipr_change(fork_path) do |fork, notes|
          Burl::Guidance.new(fork.db).set(ipr_titled(fork, "Child").id, ["a rule for Child"])
          held = ipr_holds_outside(home, fork, notes, "Outside", "outside one\noutside two")
          Burl::Guidance.new(fork.db).set(held.id, ["a rule from the fork"])
        end
        rows = ipr_rows(home.import_report(fork_path))
        rows.should contain({"guidance", "Child", false})
        rows.should contain({"guidance", "Outside", true})
      end
    end
  end

  describe "a whole copy" do
    it "rows a note whose guidance changed, where it said nothing would change" do
      ipr_copy do |home, copy_path|
        ipr_change(copy_path) do |copy, _|
          Burl::Guidance.new(copy.db).set(ipr_titled(copy, "Alpha").id, ["rule one", "rule two"])
        end
        report = home.import_report(copy_path)
        report.empty?.should be_false
        ipr_rows(report).should eq([{"guidance", "Alpha", false}])
        ipr_printed(home, copy_path, report).should contain("guidance  Alpha")
      end
    end

    it "rows a note a remark arrives on, once, with a count when there are several" do
      ipr_copy do |home, copy_path|
        ipr_change(copy_path) do |copy, _|
          beta = ipr_titled(copy, "Beta")
          remarks = Burl::Annotations.new(copy.db)
          remarks.annotate(beta.id, ipr_first_line(copy, beta.id), "first remark")
          remarks.annotate(beta.id, ipr_first_line(copy, beta.id), "second remark")
          alpha = ipr_titled(copy, "Alpha")
          remarks.annotate(alpha.id, ipr_first_line(copy, alpha.id), "one remark")
        end
        report = home.import_report(copy_path)
        ipr_rows(report).sort_by!(&.[1]).should eq([{"remark", "Alpha", false}, {"remark", "Beta (2)", false}])
      end
    end

    # A remark the copy removed is removed at home by the import
    # (ADR-0052's amendment, "more acts wins"), so its note has the row
    # too, and Apply counts it.
    it "rows a note whose remark the import removes, and counts it with one that arrives" do
      with_test_db do |home|
        notes = Burl::Notes.new(home.db)
        alpha = notes.create(nil, "Alpha", body: "alpha one")
        beta = notes.create(nil, "Beta", body: "beta one")
        remarks = Burl::Annotations.new(home.db)
        on_alpha = remarks.annotate(alpha.id, ipr_first_line(home, alpha.id), "kept at home")
        on_beta = remarks.annotate(beta.id, ipr_first_line(home, beta.id), "also at home")
        home.save
        with_scratch_path do |copy_path|
          home.publish_copy_to(copy_path)
          ipr_change(copy_path) do |copy, _|
            theirs = Burl::Annotations.new(copy.db)
            theirs.remove(on_alpha.stable_id)
            theirs.remove(on_beta.stable_id)
            theirs.annotate(beta.id, ipr_first_line(copy, beta.id), "new on the copy")
          end
          report = home.import_report(copy_path)
          ipr_rows(report).sort_by!(&.[1]).should eq([{"remark", "Alpha", false}, {"remark", "Beta (2)", false}])
          home.import_from!(copy_path).note_count.should eq(2)
          remarks.of_note(alpha.stable_id).should be_empty
        end
      end
    end

    it "rows a note whose guidance the copy cleared" do
      ipr_copy do |home, copy_path|
        ipr_change(copy_path) do |copy, _|
          Burl::Guidance.new(copy.db).set(ipr_titled(copy, "Alpha").id, [] of String)
        end
        ipr_rows(home.import_report(copy_path)).should eq([{"guidance", "Alpha", false}])
      end
    end

    it "rows every note an archived folder makes read-only, the folder first" do
      ipr_copy do |home, copy_path|
        ipr_change(copy_path) { |copy, notes| Burl::Archive.archive!(notes, ipr_titled(copy, "Folder").id) }
        archived = home.import_report(copy_path).notes.select { |row| row.kind == "archived" }.map(&.title)
        archived.should eq(["Folder", "Kept"])
      end
    end

    # The mirror: a folder the copy moved back out of the Archive, and the
    # note under it, are writable again at home after the import.
    it "rows every note a folder moved out of the Archive makes writable, the folder first" do
      with_test_db do |home|
        notes = Burl::Notes.new(home.db)
        notes.create(nil, "Alpha", body: "alpha one")
        folder = notes.create(nil, "Folder", body: "folder one")
        notes.create(folder.id, "Kept", body: "kept one")
        Burl::Archive.archive!(notes, folder.id)
        home.save
        with_scratch_path do |copy_path|
          home.publish_copy_to(copy_path)
          ipr_change(copy_path) do |copy, theirs|
            id = ipr_titled(copy, "Folder").id
            theirs.atomically do
              theirs.move(id, nil, theirs.next_sort_key(nil))
              theirs.set_archived(id, false)
            end
          end
          report = home.import_report(copy_path)
          report.notes.select { |row| row.kind == "unarchived" }.map(&.title).should eq(["Folder", "Kept"])
          report.notes.none? { |row| row.kind == "archived" }.should be_true
          home.import_from!(copy_path).note_count.should eq(report.notes.size)
          home.db.query_one("SELECT archived FROM notes WHERE title = ?", "Kept", as: Int64).should eq(0)
        end
      end
    end

    it "counts those notes in what Apply says it accepted" do
      ipr_copy do |home, copy_path|
        ipr_change(copy_path) do |copy, _|
          Burl::Guidance.new(copy.db).set(ipr_titled(copy, "Alpha").id, ["rule one", "rule two"])
          beta = ipr_titled(copy, "Beta")
          Burl::Annotations.new(copy.db).annotate(beta.id, ipr_first_line(copy, beta.id), "a remark")
        end
        previewed = home.import_report(copy_path).notes.size
        result = home.import_from!(copy_path)
        previewed.should eq(2)
        result.note_count.should eq(2)
      end
    end

    it "has no fork line and marks nothing outside" do
      ipr_copy do |home, copy_path|
        ipr_change(copy_path) { |_copy, notes| notes.create(nil, "New", body: "new one") }
        report = home.import_report(copy_path)
        report.fork.should be_nil
        report.notes.none?(&.outside).should be_true
      end
    end
  end
end
