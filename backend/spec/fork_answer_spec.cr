require "./spec_helper"
require "../src/burl/fork_answer"

# The `/sync` answer computed from home's rows (`Fork.answer`) against the
# same answer read out of a fork file (`Fork.build_only!`): the same tree,
# the same objects for the peer and the same rows. The ids a build makes up
# are read out of the file and handed to the computed one. Helpers are
# prefixed `fa_`.

private FA_WHEN = "2026-01-02T03:04:05.000Z"

private def fa_notes(db : Burl::Database) : Burl::Notes
  Burl::Notes.new(db.db)
end

private def fa_files(db : Burl::Database) : Burl::Attachments
  Burl::Attachments.new(db.db)
end

private def fa_minted(fork : Burl::Database, top_sid : String) : Burl::Fork::Minted
  notes = fa_notes(fork).all
  top = notes.find! { |n| n.stable_id == top_sid }
  lines = Burl::Guidance.raw_lines(fork.db, top.id).map(&.[3])
  folder = notes.find { |n| n.parent_id.nil? && n.title == Burl::Fork::LINKED_FOLDER }
  return Burl::Fork::Minted.new(guidance_line_ids: lines) unless folder
  Burl::Fork::Minted.new(folder.stable_id, Burl::Blocks.raw_lines(fork.db, folder.id).first?.try(&.[3]),
    folder.created_at, folder.updated_at, lines)
end

# The live half of a payload, part by part so a failure names the part.
private def fa_same(file : Burl::SyncExchange::Live, computed : Burl::SyncExchange::Live) : Nil
  computed.root.should eq(file.root)
  computed.objects.map(&.to_json).should eq(file.objects.map(&.to_json))
  computed.notes.map(&.to_json).should eq(file.notes.map(&.to_json))
  computed.retired.map(&.to_json).should eq(file.retired.map(&.to_json))
  computed.identity.map(&.to_json).should eq(file.identity.map(&.to_json))
  computed.write_conflicts.map(&.to_json).should eq(file.write_conflicts.map(&.to_json))
end

private def fa_compare(home : Burl::Database, note_id : Int64,
                       choices : Burl::Fork::Choices = Burl::Fork::SERVED_CHOICES,
                       peer_format : Int32 = Burl::Migrate::CURRENT_VERSION) : Nil
  home.save
  sid = fa_notes(home).find(note_id).not_nil!.stable_id
  with_scratch_path do |path|
    result = Burl::Fork.build_only!(home, note_id, path, choices)
    fork = Burl::Database.open(path)
    begin
      computed = Burl::Fork.answer(home, note_id, choices, peer_format, result.copy_id, fa_minted(fork, sid))
      from_file = Burl::SyncExchange.down(home, "peer", sid, fork: fork, copy_id: result.copy_id,
        peer_format: peer_format)
      from_rows = Burl::SyncExchange.down(home, "peer", sid, answer: computed, peer_format: peer_format)
      fa_same(from_file.live.not_nil!, from_rows.live.not_nil!)
      from_rows.objects.map(&.to_json).should eq(from_file.objects.map(&.to_json))
      computed.note_count.should eq(result.note_count)
      computed.guidance.should eq(result.guidance)
    ensure
      fork.close
    end
  end
end

# Top > Plan (> Deep), Twin; Elsewhere > Linked, which Plan links to; Left out.
private def fa_seed(home : Burl::Database) : Burl::Note
  notes = fa_notes(home)
  top = notes.create(nil, "Top", body: "top line\nsecond line")
  plan = notes.create(top.id, "Plan", body: "plan line\nsee [[Linked]]\nthird", icon: "star")
  notes.create(plan.id, "Deep", body: "- [ ] a task\n- [x] done", format: "todotxt")
  notes.create(top.id, "Twin", body: "twin")
  elsewhere = notes.create(nil, "Elsewhere", body: "not carried")
  notes.create(elsewhere.id, "Linked", body: "linked line")
  notes.create(nil, "Left out", body: "left out")
  top
end

private def fa_id(home : Burl::Database, title : String) : Int64
  fa_notes(home).all.find! { |n| n.title == title }.id
end

private def fa_line(home : Burl::Database, note_id : Int64, at : Int32) : String
  fa_notes(home).blocks.of(note_id)[at].stable_id
end

private def fa_case(&block : Burl::Database, Burl::Note ->) : Nil
  with_test_db do |home|
    top = fa_seed(home)
    block.call(home, top)
    fa_compare(home, top.id)
  end
end

describe "the sync answer computed from home's rows" do
  it "matches the fork file for a plain tree with a linked note" do
    fa_case { }
  end

  it "matches with nothing linked" do
    with_test_db do |home|
      note = fa_notes(home).create(nil, "Alone", body: "one\ntwo")
      fa_compare(home, note.id)
    end
  end

  it "matches with a subtree only" do
    with_test_db do |home|
      fa_seed(home)
      fa_compare(home, fa_id(home, "Plan"))
    end
  end

  it "matches after lines were edited several times" do
    fa_case do |home, _|
      plan = fa_id(home, "Plan")
      6.times do |i|
        fa_notes(home).set_body(plan, (0..(12 + i)).map { |n| "line #{n}" }.join("\n") + "\nsee [[Linked]]")
        home.save
      end
    end
  end

  it "matches with remarks live, removed and retired" do
    fa_case do |home, _|
      plan = fa_id(home, "Plan")
      remarks = Burl::Annotations.new(home.db)
      remarks.annotate(plan, fa_line(home, plan, 0), "stays", at: FA_WHEN)
      gone = remarks.annotate(plan, fa_line(home, plan, 0), "removed again", at: FA_WHEN)
      remarks.remove(gone.stable_id)
      remarks.annotate(plan, fa_line(home, plan, 2), "its line goes", at: FA_WHEN)
      fa_notes(home).set_body(plan, "plan line\nsee [[Linked]]")
    end
  end

  it "matches with guidance on the top note, a child and an ancestor" do
    with_test_db do |home|
      top = fa_seed(home)
      plan = fa_id(home, "Plan")
      guidance = Burl::Guidance.new(home.db)
      guidance.set(top.id, ["from above", "and more"])
      guidance.set(plan, ["on the forked note"])
      guidance.set(fa_id(home, "Deep"), ["on a child"])
      fa_compare(home, plan)
    end
  end

  it "matches with guidance switched off" do
    fa_case do |home, top|
      Burl::Guidance.new(home.db).set(top.id, ["a rule"])
      Burl::FileSettings.new(home.db, home.merkle).set!("guidance_enable", "false")
    end
  end

  it "matches with small files, one content under two names, and a small file stored large" do
    fa_case do |home, top|
      files = fa_files(home)
      plan = fa_id(home, "Plan")
      files.add(plan, "a.txt", "same bytes".to_slice, "text/plain")
      files.add(plan, "b.txt", "same bytes".to_slice, "text/markdown")
      files.add(top.id, "no-type.bin", "other bytes".to_slice)
      files.add_chunked(fa_id(home, "Deep"), "large-way.txt", "stored the large way".to_slice, "text/plain")
      files.add_chunked(fa_id(home, "Linked"), "again.txt", "same bytes".to_slice, "text/html")
    end
  end

  it "matches with a shortcut, which neither carries" do
    fa_case do |home, _|
      fa_files(home).add_shortcut(fa_id(home, "Plan"), "/nowhere/doc.pdf")
    end
  end

  it "matches with archived and deleted notes and a moved file" do
    fa_case do |home, _|
      notes = fa_notes(home)
      files = fa_files(home)
      deep = fa_id(home, "Deep")
      files.add(deep, "held.txt", "held bytes".to_slice, "text/plain")
      notes.set_archived(fa_id(home, "Twin"), true)
      Burl::Deleted.trash!(notes, deep)
    end
  end

  it "matches when the chosen note is in Deleted" do
    with_test_db do |home|
      fa_seed(home)
      plan = fa_id(home, "Plan")
      Burl::Deleted.trash!(fa_notes(home), plan)
      fa_compare(home, plan)
    end
  end

  it "matches with waiting write conflicts, on carried and left-out lines" do
    fa_case do |home, _|
      {"Plan", "Linked", "Left out"}.each do |title|
        id = fa_id(home, title)
        sid = fa_notes(home).find(id).not_nil!.stable_id
        home.db.exec("INSERT INTO write_conflicts (note_stable_id, block_stable_id, base_text, theirs_text, origin, created_at) " \
                     "VALUES (?, ?, ?, ?, ?, ?)", sid, fa_line(home, id, 0), "was", "theirs on #{title}", "submitted", FA_WHEN)
      end
    end
  end

  it "matches with shaders and bindings" do
    fa_case do |home, _|
      Burl::Shaders.new(home.db).create("drift", "void main() { finalColor = vec4(1.0); }")
      Burl::Bindings.new(home.db).set("divider", "drift")
    end
  end

  it "matches when two siblings share a sort key" do
    fa_case do |home, _|
      home.db.exec("UPDATE notes SET sort_key = (SELECT sort_key FROM notes WHERE title = 'Plan') WHERE title = 'Twin'")
      home.merkle.rebuild!
    end
  end

  it "matches with a very long sort key on the chosen note" do
    fa_case do |home, top|
      home.db.exec("UPDATE notes SET sort_key = ? WHERE id = ?", "z" * 200, top.id)
      home.merkle.rebuild!
    end
  end

  it "matches for a peer at an older format" do
    with_test_db do |home|
      top = fa_seed(home)
      fa_compare(home, top.id, peer_format: 30)
    end
  end

  {1, 2, 3, 4, 5, 6, 7, 8}.each do |seed|
    it "matches over a random notebook, seed #{seed}" do
      with_test_db do |home|
        random = Random.new(seed)
        notes = fa_notes(home)
        files = fa_files(home)
        remarks = Burl::Annotations.new(home.db)
        top = notes.create(nil, "Top", body: "top")
        ids = [top.id]
        ids << notes.create(nil, "Outside", body: "outside").id
        150.times do |step|
          id = ids.sample(random)
          case random.rand(9)
          when 0
            ids << notes.create(id, "N#{step}", body: "see [[N#{random.rand(step + 1)}]]\nline #{step}").id
          when 1
            notes.set_body(id, Array.new(random.rand(0..6)) { "text #{random.rand(20)}" }.join("\n"))
          when 2
            lines = notes.blocks.of(id)
            remarks.annotate(id, lines.sample(random).stable_id, "remark #{step}", at: FA_WHEN) unless lines.empty?
          when 3
            live = remarks.of(id)
            remarks.remove(live.sample(random).stable_id) unless live.empty?
          when 4
            files.add(id, "f#{step}.txt", "bytes #{random.rand(8)}".to_slice, "text/plain")
          when 5
            content = "bytes #{random.rand(8)}".to_slice
            digest = Burl::Attachments.content_digest(content)
            # One note holds one content the large way once.
            twice = home.db.query_one("SELECT COUNT(*) FROM note_files nf JOIN files f ON f.id = nf.file_id " \
                                      "WHERE nf.note_id = ? AND f.content_hash = ?", id, digest, as: Int64) > 0
            files.add_chunked(id, "g#{step}.txt", content, "text/plain") unless twice
          when 6
            Burl::Guidance.new(home.db).set(id, ["rule #{step}"])
          when 7
            held = files.list(id)
            files.remove(held.sample(random)) unless held.empty?
          else
            home.save
          end
        end
        fa_compare(home, top.id)
      end
    end
  end
end
