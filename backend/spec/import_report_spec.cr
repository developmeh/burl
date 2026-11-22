require "./spec_helper"

# The dry run over reintegration (#149, ADR-0026): `Import.report` says
# what a drain would do, having written to neither file.
#
# Specced apart from `import_spec.cr` for that file's own reason — the
# two halves fail apart. An engine that merges wrongly and a report that
# describes a correct merge wrongly both show up as "the preview did not
# match", and only separate examples say which. Fixtures go through the
# real verbs here too, because a report is only worth anything if the
# thing it previews is the real merge.
#
# The load-bearing example is the last one: report, then drain, then
# recompute the change set from the database's own before/after rows and
# demand the report predicted it. That comparison is deliberately written
# out here in SQL rather than borrowed from `Import` — a report checked
# against its own machinery would prove only that the machinery is
# consistent with itself.

private def with_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      notes.create(nil, "Beta", body: "(A) task")
      parent = notes.create(nil, "Parent")
      notes.create(parent.id, "Child", body: "leaf")
      home.save
      copy_id = home.publish_copy_to(copy_path)
      yield home, copy_path, copy_id
    end
  end
end

private def with_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Notes.new(copy.db), Burl::Blocks.new(copy.db)
  ensure
    copy.save
    copy.close
  end
end

private def note_titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } ||
    raise "no note titled #{title.inspect}"
end

private def block_sid(db : Burl::Database, title : String, index : Int32) : String
  Burl::Blocks.new(db.db).of(note_titled(db, title).id)[index].stable_id
end

private def sid_of(db : Burl::Database, title : String) : String
  note_titled(db, title).stable_id
end

# The hashed scalar fields of every note, keyed by stable id.
private alias NoteFields = NamedTuple(
  parent: String?, sort_key: String, title: String, format: String,
  extension: String?, icon: String?, rich_spans: String?)

private def notes_of(db : Burl::Database) : Hash(String, NoteFields)
  rows = {} of String => NoteFields
  db.db.query(<<-SQL) do |rs|
    SELECT n.stable_id, p.stable_id, n.sort_key, n.title, n.format,
           n.extension, n.icon, n.rich_spans
    FROM notes n LEFT JOIN notes p ON p.id = n.parent_id
    SQL
    rs.each do
      sid = rs.read(String)
      rows[sid] = {
        parent: rs.read(String?), sort_key: rs.read(String), title: rs.read(String),
        format: rs.read(String), extension: rs.read(String?),
        icon: rs.read(String?), rich_spans: rs.read(String?),
      }
    end
  end
  rows
end

# Every block in the file, keyed by *block* stable id — which is unique
# file-wide, so this is also how a block that changed notes is spotted.
private def blocks_of(db : Burl::Database) : Hash(String, {String, String, String?})
  rows = {} of String => {String, String, String?}
  db.db.query(<<-SQL) do |rs|
    SELECT b.stable_id, n.stable_id, b.text, b.rich_spans
    FROM blocks b JOIN notes n ON n.id = b.note_id
    SQL
    rs.each { rows[rs.read(String)] = {rs.read(String), rs.read(String), rs.read(String?)} }
  end
  rows
end

# The note changes a drain actually made, from the rows either side of
# it, in `Import::NoteChange`'s vocabulary.
private def note_changes_between(before : Hash(String, NoteFields),
                                 after : Hash(String, NoteFields)) : Set({String, String})
  changes = Set({String, String}).new
  after.each do |sid, now|
    was = before[sid]?
    if was.nil?
      changes << {sid, "created"}
      next
    end
    changes << {sid, "moved"} if was[:parent] != now[:parent] || was[:sort_key] != now[:sort_key]
    changes << {sid, "renamed"} if was[:title] != now[:title]
    if was[:format] != now[:format] || was[:extension] != now[:extension] ||
       was[:icon] != now[:icon]
      changes << {sid, "retitled"}
    end
    changes << {sid, "restyled"} if was[:rich_spans] != now[:rich_spans]
  end
  before.each_key { |sid| changes << {sid, "deleted"} unless after.has_key?(sid) }
  changes
end

# The block changes a drain actually made. Blocks of a note that arrived
# or left whole are excluded, which is `Import::BlockChange`'s documented
# rule and not a convenience: such a note's own row is the whole story,
# and enumerating its lines would bury it.
private def block_changes_between(before_notes : Hash(String, NoteFields),
                                  after_notes : Hash(String, NoteFields),
                                  before : Hash(String, {String, String, String?}),
                                  after : Hash(String, {String, String, String?})) : Set({String, String})
  survivor = ->(note_sid : String) do
    before_notes.has_key?(note_sid) && after_notes.has_key?(note_sid)
  end
  changes = Set({String, String}).new
  after.each do |block_sid, (note_sid, text, spans)|
    next unless survivor.call(note_sid)
    if was = before[block_sid]?
      next if was[1] == text && was[2] == spans
      changes << {block_sid, "merged"}
    else
      changes << {block_sid, "added"}
    end
  end
  before.each do |block_sid, (note_sid, _, _)|
    next unless survivor.call(note_sid)
    changes << {block_sid, "removed"} unless after.has_key?(block_sid)
  end
  changes
end

private def note_kinds(report : Burl::Import::Report) : Set({String, String})
  report.notes.map { |change| {change.stable_id, change.kind} }.to_set
end

private def block_kinds(report : Burl::Import::Report) : Set({String, String})
  report.blocks.reject { |change| change.kind == "conflict" }
    .map { |change| {change.block_stable_id, change.kind} }.to_set
end

# Everything about the home file a drain would move, and nothing a read
# can move: the bytes on disk, when they were last written, and every
# row reintegration touches.
private def untouched_state(db : Burl::Database, path : String)
  info = File.info(path)
  {
    info.size, info.modification_time,
    db.merkle.root_hash,
    db.db.scalar("SELECT COUNT(*) FROM imports").as(Int64),
    db.db.scalar("SELECT COUNT(*) FROM merge_conflicts").as(Int64),
    db.db.scalar("SELECT COUNT(*) FROM published_copies WHERE consumed_root IS NOT NULL").as(Int64),
    db.db.scalar("SELECT COUNT(*) FROM notes").as(Int64),
    db.db.scalar("SELECT COUNT(*) FROM blocks").as(Int64),
  }
end

describe Burl::Import do
  describe ".report" do
    it "describes a clean drain without writing to either file" do
      with_fork do |home, copy_path, copy_id|
        with_copy(copy_path) do |copy, notes, blocks|
          notes.create(nil, "Written on the road", body: "only the copy has this")
          blocks.set_text(block_sid(copy, "Child", 0), "leaf, watered")
        end
        home_before = untouched_state(home, home.path)
        copy_before = File.info(copy_path)

        report = home.import_report(copy_path)

        report.nothing_to_do.should be_false
        report.clean?.should be_true
        report.empty?.should be_false
        report.copy_id.should eq(copy_id)
        report.conflict_count.should eq(0)
        report.base_root.should eq(home.merkle.root_hash_named("fork:#{copy_id}"))

        report.notes.map(&.kind).should eq(["created"])
        report.notes.first.title.should eq("Written on the road")

        # The copy's edit to *Child*, which mine never touched: one
        # block, changed, no question attached to it.
        report.blocks.size.should eq(1)
        change = report.blocks.first
        change.kind.should eq("merged")
        change.note_title.should eq("Child")
        change.block_stable_id.should eq(block_sid(home, "Child", 0))
        change.preview.should eq("leaf, watered")

        # The whole point: nothing moved.
        untouched_state(home, home.path).should eq(home_before)
        File.info(copy_path).size.should eq(copy_before.size)
        File.info(copy_path).modification_time.should eq(copy_before.modification_time)
        note_titled(home, "Child").body.should eq("leaf")
        Burl::Notes.new(home.db).all.map(&.title).should_not contain("Written on the road")
      end
    end

    it "says a block would conflict before anything is queued" do
      with_fork do |home, copy_path, _|
        sid = block_sid(home, "Alpha", 1)
        Burl::Blocks.new(home.db).set_text(sid, "TWO at home")
        with_copy(copy_path) do |_, _, blocks|
          blocks.set_text(sid, "two, on the train")
        end

        report = home.import_report(copy_path)
        report.conflict_count.should eq(1)
        report.clean?.should be_false
        report.empty?.should be_false

        conflict = report.blocks.find { |change| change.kind == "conflict" }.not_nil!
        conflict.block_stable_id.should eq(sid)
        conflict.note_title.should eq("Alpha")
        conflict.note_stable_id.should eq(sid_of(home, "Alpha"))
        # Theirs' text: mine is still in the note and can be read there.
        conflict.preview.should eq("two, on the train")

        # A conflicted block keeps mine, so it is not *also* reported as
        # changing — and the queue it describes does not exist yet.
        report.blocks.count { |change| change.kind == "merged" }.should eq(0)
        home.pending_conflict_count.should eq(0)
        home.db.scalar("SELECT COUNT(*) FROM merge_conflicts").should eq(0)
        note_titled(home, "Alpha").body.should eq("one\nTWO at home\nthree")
      end
    end

    it "names the scalar fields when both sides changed a note's own fields" do
      with_fork do |home, copy_path, _|
        Burl::Notes.new(home.db).set_icon(note_titled(home, "Beta").id, "🏠")
        with_copy(copy_path) do |copy, notes, _|
          notes.set_icon(note_titled(copy, "Beta").id, "🚂")
        end

        report = home.import_report(copy_path)
        report.conflict_count.should eq(1)
        conflict = report.blocks.find { |change| change.kind == "conflict" }.not_nil!
        # The note-scalar convention: the note's own stable id parked in
        # the block slot, and fields named where text would be.
        conflict.block_stable_id.should eq(conflict.note_stable_id)
        conflict.block_stable_id.should eq(sid_of(home, "Beta"))
        conflict.preview.should eq("icon")
      end
    end

    it "reports nothing to do for a copy already consumed at this root" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, blocks|
          blocks.set_text(block_sid(copy, "Child", 0), "leaf, once")
        end
        first = home.import_from!(copy_path)
        first.nothing_to_do.should be_false

        report = home.import_report(copy_path)
        report.nothing_to_do.should be_true
        report.empty?.should be_true
        report.clean?.should be_true
        report.detail.should eq("import successful, no changes")
        report.theirs_root.should eq(report.base_root)
        report.notes.should be_empty
        report.blocks.should be_empty
      end
    end

    it "reports an empty drain when theirs moved and nothing of it applies" do
      with_fork do |home, copy_path, _|
        # Both sides delete the same note. Theirs' root has moved, so
        # this is not the already-consumed non-event — and there is
        # still nothing left to do.
        Burl::Notes.new(home.db).delete(note_titled(home, "Beta").id)
        with_copy(copy_path) do |copy, notes, _|
          notes.delete(note_titled(copy, "Beta").id)
        end

        report = home.import_report(copy_path)
        report.nothing_to_do.should be_false
        report.theirs_root.should_not eq(report.base_root)
        report.empty?.should be_true
        report.clean?.should be_true
      end
    end

    it "refuses exactly what the drain refuses" do
      with_test_db do |other|
        Burl::Notes.new(other.db).create(nil, "Stranger", body: "different lineage")
        other.save
        with_scratch_path do |foreign_path|
          other.publish_copy_to(foreign_path)
          with_fork do |home, _, _|
            expect_raises(Burl::Import::Refused, /no common root/) do
              home.import_report(foreign_path)
            end
          end
        end
      end
    end

    # The preview takes exactly what the drain takes, which is the
    # property this whole file is about -- so both halves of #195 had to
    # arrive here too: the `#save_copy_to` file the File menu writes, and
    # the bytes somebody copied outside burl entirely. The second used to
    # be this example's refusal; discovery answers it now, and the
    # preview has to say so or it would be talking the user out of a
    # drain that works.
    #
    # `copy_id` is the visible difference between the two, and it is
    # asserted rather than left implied: the stamped source reports the
    # id it was published under, and the discovered one reports none at
    # all -- which is what the CLI and `burl_merge_report` render.
    it "previews a copy made by save_copy_to, and bytes copied outside burl" do
      with_fork do |home, _, _|
        with_scratch_path do |copy_path|
          home.save_copy_to(copy_path)
          with_copy(copy_path) do |copy, _, blocks|
            blocks.set_text(block_sid(copy, "Alpha", 0), "reworked on the copy")
          end
          report = home.import_report(copy_path)
          report.nothing_to_do.should be_false
          report.empty?.should be_false
          report.copy_id.should_not be_nil
        end

        with_scratch_path do |raw_path|
          # Saved first: `wal_autocheckpoint=0` keeps the publish's pin
          # in home's WAL, and `cp` only takes the main file.
          home.save
          File.copy(home.path, raw_path)
          with_copy(raw_path) do |copy, _, blocks|
            blocks.set_text(block_sid(copy, "Beta", 0), "typed on the other machine")
          end
          before = home.db.scalar("SELECT count(*) FROM objects").as(Int64)
          report = home.import_report(raw_path)
          report.copy_id.should be_nil
          report.nothing_to_do.should be_false
          report.empty?.should be_false
          # The dry run's own rule, unchanged by the wider gate: home is
          # only ever read. Everything above happened on a `VACUUM INTO`
          # mirror.
          home.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(before)
        end
      end
    end

    # #388, on the dry run. `.report` reaches the same `read_source`, so
    # both directions have to hold here too -- a preview that refuses a
    # file the drain would accept is worse than no preview, because it
    # is the screen somebody decides from.
    it "previews a source stamped ahead whose schema is current (#388)" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, notes, _|
          notes.create(nil, "Theirs", body: "from the stamped copy")
          copy.db.exec "PRAGMA user_version = 99"
        end
        report = home.import_report(copy_path)
        report.nothing_to_do.should be_false
        # And the preview is still a preview: nothing adopted.
        home.db.scalar("SELECT count(*) FROM notes WHERE title = 'Theirs'").as(Int64).should eq(0)
      end
    end

    it "refuses a source whose schema holds structure this build does not know (#388)" do
      with_fork do |home, copy_path, _|
        with_copy(copy_path) do |copy, _, _|
          copy.db.exec "CREATE TABLE zz_from_a_later_build (id INTEGER PRIMARY KEY)"
        end
        expect_raises(Burl::Import::Refused, /zz_from_a_later_build/) do
          home.import_report(copy_path)
        end
      end
    end

    it "refuses this database as its own source" do
      with_fork do |home, _, _|
        expect_raises(Burl::Import::Refused, /is this database, not a copy of it/) do
          home.import_report(home.path)
        end
      end
    end

    it "predicts the drain that follows it, change for change" do
      with_fork do |home, copy_path, _|
        alpha_0 = block_sid(home, "Alpha", 0)
        alpha_1 = block_sid(home, "Alpha", 1)
        alpha_2 = block_sid(home, "Alpha", 2)
        child_0 = block_sid(home, "Child", 0)

        # Theirs: a note created, one renamed *and* moved, one given an
        # icon, a block taken cleanly, a block deleted, a block added,
        # and one block edited over an edit of mine.
        with_copy(copy_path) do |copy, notes, blocks|
          notes.create(nil, "Written on the road", body: "only the copy has this")
          beta = note_titled(copy, "Beta")
          notes.rename(beta.id, "Beta prime")
          notes.move(beta.id, note_titled(copy, "Parent").id,
            Burl::SortKey.key_between(nil, nil, "report-spec-device"))
          notes.set_icon(note_titled(copy, "Parent").id, "★")
          blocks.set_text(alpha_0, "one, on the road")
          blocks.delete(alpha_2)
          blocks.set_text(alpha_1, "two, on the train")
          notes.set_body(note_titled(copy, "Child").id, "leaf\nand a second line")
        end
        # Mine: one block edited into the same line theirs edited.
        Burl::Blocks.new(home.db).set_text(alpha_1, "TWO at home")

        report = home.import_report(copy_path)

        before_notes = notes_of(home)
        before_blocks = blocks_of(home)
        result = home.import_from!(copy_path)
        after_notes = notes_of(home)
        after_blocks = blocks_of(home)

        # The report is the drain's own account of itself, so the counts
        # have to be the same number and not merely both non-zero.
        report.conflict_count.should eq(result.conflict_count)
        report.conflict_count.should eq(1)
        report.blocks.count { |change| change.kind == "conflict" }.should eq(1)
        report.theirs_root.should_not eq(report.base_root)

        note_kinds(report).should eq(note_changes_between(before_notes, after_notes))
        block_kinds(report).should eq(
          block_changes_between(before_notes, after_notes, before_blocks, after_blocks))

        # And the change set is the interesting one, not a degenerate
        # agreement between two empty sets.
        note_kinds(report).should eq(Set{
          {sid_of(home, "Written on the road"), "created"},
          {sid_of(home, "Beta prime"), "moved"},
          {sid_of(home, "Beta prime"), "renamed"},
          {sid_of(home, "Parent"), "retitled"},
        })
        block_kinds(report).should eq(Set{
          {alpha_0, "merged"},
          {alpha_2, "removed"},
          {blocks_of(home).find { |_, (_, text, _)| text == "and a second line" }.not_nil![0], "added"},
        })

        # Titles are the post-drain ones, so a renamed note is named the
        # way the tree will name it afterwards.
        report.notes.find { |change| change.kind == "renamed" }.not_nil!
          .title.should eq("Beta prime")

        # The conflict the report promised is the row that was queued.
        queued = home.pending_conflicts
        queued.size.should eq(1)
        predicted = report.blocks.find { |change| change.kind == "conflict" }.not_nil!
        queued.first.block_stable_id.should eq(predicted.block_stable_id)
        queued.first.theirs_text.should eq(predicted.preview)
        queued.first.note_title.should eq(predicted.note_title)

        Burl::Blocks.new(home.db).consistent?.should be_true
        home.merkle.consistent?.should be_true
      end
    end

    it "leaves the drain that follows it able to run, twice over" do
      # A report is not a consumption: running one must not advance the
      # fork pin, stamp `published_copies`, or otherwise make the drain
      # behind it a no-op.
      with_fork do |home, copy_path, copy_id|
        with_copy(copy_path) do |copy, _, blocks|
          blocks.set_text(block_sid(copy, "Child", 0), "leaf, watered")
        end

        first = home.import_report(copy_path)
        second = home.import_report(copy_path)
        second.notes.map(&.kind).should eq(first.notes.map(&.kind))
        second.blocks.map(&.kind).should eq(first.blocks.map(&.kind))
        home.merkle.root_hash_named("fork:#{copy_id}").should eq(first.base_root)

        home.import_from!(copy_path).nothing_to_do.should be_false
        note_titled(home, "Child").body.should eq("leaf, watered")
      end
    end
  end
end
