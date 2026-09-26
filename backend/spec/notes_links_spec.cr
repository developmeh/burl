require "./spec_helper"

# D7 (ticket #1): `links` rows of kind `ref` are derived from note
# bodies. These are the specs for the derivation staying true as either
# side moves -- the body that writes the link, and the title that
# receives it.
describe Burl::Notes do
  describe "wikilinks" do
    it "writes a link row when a body names an existing note" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        target = notes.create(nil, "Storage engine")
        source = notes.create(nil, "Design", body: "as in [[Storage engine]]")

        notes.links_out(source.id).map(&.title).should eq(["Storage engine"])
        notes.backlinks(target.id).map(&.title).should eq(["Design"])
      end
    end

    it "follows the body as it is edited" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        a = notes.create(nil, "A")
        b = notes.create(nil, "B")
        source = notes.create(nil, "Source", body: "[[A]]")
        notes.links_out(source.id).map(&.title).should eq(["A"])

        notes.set_body(source.id, "[[A]] and [[B]]")
        notes.links_out(source.id).map(&.title).should eq(["A", "B"])

        notes.set_body(source.id, "[[B]] only")
        notes.links_out(source.id).map(&.title).should eq(["B"])
        notes.backlinks(a.id).should be_empty
        notes.backlinks(b.id).map(&.title).should eq(["Source"])

        notes.set_body(source.id, "no links at all")
        notes.links_out(source.id).should be_empty
      end
    end

    it "leaves an unchanged link alone rather than rewriting it" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Target")
        source = notes.create(nil, "Source", body: "[[Target]]")

        created_at = db.db.scalar("SELECT created_at FROM links WHERE src_id = ?", source.id).as(String)
        # Every body flush calls this; a delete-all/insert-all
        # reconciler would reset `created_at` on each autosave, which is
        # the observable difference between diffing and rewriting.
        notes.set_body(source.id, "[[Target]] with more prose after it")
        db.db.scalar("SELECT created_at FROM links WHERE src_id = ?", source.id).as(String)
          .should eq(created_at)
      end
    end

    it "resolves a link written before its target existed" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        # Mention it, then make it -- the order people actually write in.
        source = notes.create(nil, "Source", body: "see [[Ideas]]")
        notes.links_out(source.id).should be_empty

        ideas = notes.create(nil, "Ideas")
        notes.links_out(source.id).map(&.title).should eq(["Ideas"])
        notes.backlinks(ideas.id).map(&.title).should eq(["Source"])
      end
    end

    it "re-resolves both sides of a rename" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        target = notes.create(nil, "Old name")
        source = notes.create(nil, "Source", body: "[[Old name]] and [[New name]]")
        notes.links_out(source.id).map(&.title).should eq(["Old name"])

        notes.rename(target.id, "New name")

        # Before ticket #43 this left `[[Old name]]` dangling and
        # `[[New name]]` newly resolved -- the text said both and only
        # the second named anything. Both now point at the same note,
        # and for two different reasons: the first was bound on the way
        # *into* the rename, while the old title still resolved, and the
        # second on the way out of it, the moment the new one did.
        notes.links_out(source.id).map(&.title).should eq(["New name"])
        # Every visible character is where it was -- the ` and ` between
        # them included. The only difference is 34 characters per link
        # that nothing displays, which is the whole argument that this
        # does not break `#rename`'s promise about prose.
        body = notes.find(source.id).not_nil!.body
        body.should eq("[[Old name::#{target.stable_id}]] " \
                       "and [[New name::#{target.stable_id}]]")
        body.gsub("::#{target.stable_id}", "")
          .should eq("[[Old name]] and [[New name]]")
      end
    end

    it "matches titles case-insensitively" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Storage Engine")
        source = notes.create(nil, "Source", body: "[[storage engine]]")
        notes.links_out(source.id).map(&.title).should eq(["Storage Engine"])
      end
    end

    it "breaks a duplicate-title tie by lowest id, deterministically" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        first = notes.create(nil, "Notes")
        second = notes.create(nil, "Notes")
        source = notes.create(nil, "Source", body: "[[Notes]]")

        notes.links_out(source.id).map(&.id).should eq([first.id])
        notes.backlinks(second.id).should be_empty
      end
    end

    it "ignores a note linking to itself" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        # schema.sql's CHECK (src_id <> dst_id) would raise out of an
        # autosave; dropping it is what keeps `[[This note]]` an
        # ordinary thing to type.
        note = notes.create(nil, "This note", body: "about [[This note]] itself")
        notes.links_out(note.id).should be_empty
        notes.backlinks(note.id).should be_empty
      end
    end

    it "writes one row for a target named twice" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        target = notes.create(nil, "Target")
        source = notes.create(nil, "Source", body: "[[Target]] ... [[Target|again]]")
        notes.links_out(source.id).map(&.title).should eq(["Target"])
        db.db.scalar("SELECT count(*) FROM links WHERE src_id = ?", source.id).should eq(1)
      end
    end

    it "resolves a labelled link by its target, not its label" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Storage engine")
        notes.create(nil, "the notes on it")
        source = notes.create(nil, "Source", body: "[[Storage engine|the notes on it]]")
        notes.links_out(source.id).map(&.title).should eq(["Storage engine"])
      end
    end

    it "resolves a title containing LIKE wildcards" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source", body: "[[100% done_now]]")
        notes.create(nil, "100% done_now")
        # `%` and `_` are wildcards in the referrer scan; unescaped,
        # this would either match everything or nothing.
        notes.links_out(source.id).map(&.title).should eq(["100% done_now"])
      end
    end

    it "drops the edges when a note is deleted and rebuilds them on restore" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        hub = notes.create(nil, "Hub", body: "points at [[Spoke]]")
        spoke = notes.create(nil, "Spoke", body: "points back at [[Hub]]")
        notes.links_out(hub.id).map(&.title).should eq(["Spoke"])
        notes.backlinks(hub.id).map(&.title).should eq(["Spoke"])

        captured = notes.find(spoke.id).not_nil!
        notes.delete(spoke.id)
        notes.links_out(hub.id).should be_empty
        notes.backlinks(hub.id).should be_empty

        # Ticket #10: undo restores the row, and both directions of its
        # links come back with it -- the outgoing ones from its own
        # body, the incoming ones from everybody else's.
        notes.restore(captured)
        notes.links_out(hub.id).map(&.title).should eq(["Spoke"])
        notes.backlinks(hub.id).map(&.title).should eq(["Spoke"])
      end
    end
  end

  # --- ticket #43: `[[Text::id]]`, bound on resolve ---------------------

  describe "binding a stable id into a link" do
    it "writes the id in when the title finally resolves" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source", body: "see [[Ideas]] and [[Nope]]")
        # Nothing to bind to yet, so nothing is written.
        notes.find(source.id).not_nil!.body.should eq("see [[Ideas]] and [[Nope]]")

        ideas = notes.create(nil, "Ideas")
        notes.find(source.id).not_nil!.body
          .should eq("see [[Ideas::#{ideas.stable_id}]] and [[Nope]]")
      end
    end

    it "survives a rename of its target, which is the whole point" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        target = notes.create(nil, "Ideas")
        source = notes.create(nil, "Source", body: "see [[Ideas]]")
        notes.links_out(source.id).map(&.title).should eq(["Ideas"])

        notes.rename(target.id, "Thoughts")

        # `#rename` still rewrites nobody's prose -- the text half says
        # "Ideas" and no note is called that any more -- and the link
        # still resolves, because it stopped being resolved by name.
        body = notes.find(source.id).not_nil!.body
        body.should eq("see [[Ideas::#{target.stable_id}]]")
        notes.links_out(source.id).map(&.title).should eq(["Thoughts"])
      end
    end

    it "changes no visible character, spacing and labels included" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source",
          body: "a [[ Ideas ]] and a [[Ideas|the good ones]]\nand a tail")
        ideas = notes.create(nil, "Ideas")

        body = notes.find(source.id).not_nil!.body
        body.should eq("a [[ Ideas::#{ideas.stable_id} ]] and a " \
                       "[[Ideas::#{ideas.stable_id}|the good ones]]\nand a tail")
        # The argument that this does not break `#rename`'s promise,
        # made as an assertion: take the invisible half back out and the
        # prose is character-for-character what the person typed.
        body.gsub("::#{ideas.stable_id}", "")
          .should eq("a [[ Ideas ]] and a [[Ideas|the good ones]]\nand a tail")
      end
    end

    it "is idempotent -- a second sweep writes nothing at all" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source", body: "see [[Ideas]]")
        notes.create(nil, "Ideas")
        bound = notes.find(source.id).not_nil!.body

        # Directly, and through the sweep that fires on create/rename.
        notes.bind_link_ids!(source.id, bound).should be_nil
        notes.resync_referrers!("Ideas")
        notes.find(source.id).not_nil!.body.should eq(bound)
      end
    end

    it "leaves updated_at alone, because nothing visible changed" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source", body: "see [[Ideas]]")
        # A timestamp far enough in the past that the assertion cannot
        # pass by two writes landing in the same millisecond. Writing
        # only `updated_at` does not fire `notes_set_updated_at`, which
        # is the same property the binder relies on.
        before = "2020-01-01T00:00:00.000Z"
        db.db.exec "UPDATE notes SET updated_at = :ts WHERE id = :id", before, source.id

        notes.create(nil, "Ideas")

        after = notes.find(source.id).not_nil!
        after.body.should_not eq("see [[Ideas]]")
        # `notes_set_updated_at` fired on the body write and was put
        # back by a second UPDATE of a column it does not watch. An
        # invisible rewrite must not make a dozen unrelated notes report
        # themselves as just-modified because somebody renamed one.
        after.updated_at.should eq(before)
      end
    end

    it "shifts rich_spans, so styling still describes the same words" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        #             0         1         2
        #             0123456789012345678901
        body = "Bold [[Ideas]] plain"
        source = notes.create(nil, "Source", body: body, format: "richtext")
        # "Bold" [0,4), and " plain" [14,20) -- one run either side of
        # the link, which is what proves the insertion moved the right
        # one and only the right one.
        notes.set_rich_spans(source.id, %([{"from":0,"to":4,"bold":true},{"from":14,"to":20}]))

        ideas = notes.create(nil, "Ideas")

        note = notes.find(source.id).not_nil!
        note.body.should eq("Bold [[Ideas::#{ideas.stable_id}]] plain")
        note.rich_spans.should eq(%([{"from":0,"to":4,"bold":true},{"from":48,"to":54}]))
        # The proof that matters is not the numbers but what they now
        # cover: the same two words.
        note.body[0, 4].should eq("Bold")
        note.body[48, 6].should eq(" plain")
      end
    end

    it "does not bind on a body flush, which runs under a live caret" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Ideas")
        source = notes.create(nil, "Source")
        notes.set_body(source.id, "typing [[Ideas]] right now")

        # `#set_body` is the autosave path: the person still has the
        # unbound text in an editor, and a row rewritten underneath them
        # would just be flushed back over on the next keystroke. The
        # *edge* is resolved immediately, which is what the UI shows.
        notes.find(source.id).not_nil!.body.should eq("typing [[Ideas]] right now")
        notes.links_out(source.id).map(&.title).should eq(["Ideas"])
      end
    end
  end

  describe "following a bound link" do
    it "resolves by id and never falls back to the title" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        target = notes.create(nil, "Ideas")
        decoy = notes.create(nil, "Ideas")
        source = notes.create(nil, "Source", body: "[[Ideas::#{decoy.stable_id}]]")

        # The decoy is the *second* note called Ideas, so a title match
        # would have answered `target` -- lowest rowid wins. The id says
        # otherwise, and the id is authoritative.
        notes.links_out(source.id).map(&.id).should eq([decoy.id])
        notes.resolve_title("Ideas").should eq(target.id)
      end
    end

    it "dangles rather than re-guessing when its id names nothing here" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Ideas")
        source = notes.create(nil, "Source",
          body: "[[Ideas::00000000000000000000000000000000]]")

        # There *is* a note called Ideas. A title fall-back would find
        # it, and would be wrong: this link names a note that is not in
        # this database -- deleted, or written on a device that has not
        # synced yet.
        notes.links_out(source.id).should be_empty
      end
    end

    it "re-resolves exactly on restore, rather than by title match" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        hub = notes.create(nil, "Hub", body: "points at [[Spoke]]")
        spoke = notes.create(nil, "Spoke")
        # A third note, so that deleting `spoke` does not leave its
        # rowid as the next one SQLite hands out -- the impostor below
        # has to be a *different* note, not the same row under a new
        # name, or this spec proves nothing.
        notes.create(nil, "Filler")
        captured = notes.find(spoke.id).not_nil!
        notes.find(hub.id).not_nil!.body
          .should eq("points at [[Spoke::#{spoke.stable_id}]]")

        notes.delete(spoke.id)
        notes.links_out(hub.id).should be_empty
        # An impostor takes the name while the real one is gone. This is
        # what "restore re-resolves exactly" is worth: the link comes
        # back pointing at the note it always pointed at, not at
        # whatever is called Spoke by then.
        impostor = notes.create(nil, "Spoke")
        notes.links_out(hub.id).should be_empty

        notes.restore(captured)
        notes.links_out(hub.id).map(&.id).should eq([spoke.id])
        notes.links_out(hub.id).map(&.id).should_not eq([impostor.id])
      end
    end

    it "counts two links reading the same but pointing differently" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        first = notes.create(nil, "Ideas")
        second = notes.create(nil, "Ideas")
        source = notes.create(nil, "Source",
          body: "[[Ideas::#{first.stable_id}]] and [[Ideas::#{second.stable_id}]]")
        notes.links_out(source.id).map(&.id).sort.should eq([first.id, second.id].sort)
      end
    end
  end

  # Plan note 188, slice 2: `![[Title::<line id>]]` names a *line*, and
  # the edge goes to the note that line is in.
  describe "embeds" do
    it "writes a ref row from the host to the note holding the line" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source", body: "alpha\nbeta")
        line = notes.blocks.of(source.id)[1].stable_id
        host = notes.create(nil, "Host", body: "![[Source::#{line}|beta]]")

        notes.backlinks(source.id).map(&.title).should eq(["Host"])
        notes.links_out(host.id).map(&.title).should eq(["Source"])
        db.db.scalar("SELECT kind FROM links WHERE src_id = ?", host.id).should eq("ref")
      end
    end

    it "writes one for an embed in any format and in any position" do
      # The coordinator's Q1 ruling, 2026-09-26: the backend cannot tell a
      # card from an embed inside a sentence without cmark, and does not
      # try -- every bound embed whose line exists is an edge.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source", body: "alpha")
        line = notes.blocks.of(source.id)[0].stable_id
        inline = notes.create(nil, "Inline", body: "as cited in ![[Source::#{line}]] here")
        todo = notes.create(nil, "Todo", body: "(A) read ![[Source::#{line}]]", format: "todotxt")

        notes.backlinks(source.id).map(&.title).should eq(["Inline", "Todo"])
        notes.links_out(inline.id).map(&.title).should eq(["Source"])
        notes.links_out(todo.id).map(&.title).should eq(["Source"])
      end
    end

    it "lists a note once however many of its lines a body embeds" do
      # No `DISTINCT` on `#backlinks`/`#links_out`, and none needed: an
      # edge is one row per `{src, dst, kind}` -- `links`' PRIMARY KEY --
      # and `Notes#reconcile_links!` collects a `Set(Int64)` of note ids.
      # ADR-0016's DISTINCT warning is about `links` gaining a block
      # column; if it ever does, this is the example that goes red.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source", body: "alpha\nbeta")
        ids = notes.blocks.of(source.id).map(&.stable_id)
        host = notes.create(nil, "Host",
          body: "![[Source::#{ids[0]}]]\n![[Source::#{ids[1]}]]\nand [[Source]]")

        notes.links_out(host.id).map(&.title).should eq(["Source"])
        notes.backlinks(source.id).map(&.title).should eq(["Host"])
        db.db.scalar("SELECT COUNT(*) FROM links WHERE src_id = ?", host.id).should eq(1)
      end
    end

    it "keeps the edge when a plain link carrying the same id comes first" do
      # `WikiLinks.distinct` once keyed on the id alone, and the plain
      # link -- a note id that names nothing, so it dangles -- swallowed
      # the embed after it.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source", body: "alpha")
        line = notes.blocks.of(source.id)[0].stable_id
        host = notes.create(nil, "Host", body: "[[Source::#{line}]]\n![[Source::#{line}]]")

        notes.links_out(host.id).map(&.title).should eq(["Source"])
      end
    end

    it "keeps the edge when a plain link carrying the same id comes after" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source", body: "alpha")
        line = notes.blocks.of(source.id)[0].stable_id
        host = notes.create(nil, "Host", body: "![[Source::#{line}]]\n[[Source::#{line}]]")

        notes.links_out(host.id).map(&.title).should eq(["Source"])
      end
    end

    it "writes no row for an embed whose line is not here" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source", body: "alpha")
        host = notes.create(nil, "Host", body: "![[Source::#{"0" * 32}]]")

        notes.links_out(host.id).should be_empty
        notes.backlinks(source.id).should be_empty
      end
    end

    it "writes no row for a note embedding its own line" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Self", body: "alpha")
        line = notes.blocks.of(note.id)[0].stable_id
        notes.set_body_lines(note.id, [{line, "alpha"}, {nil, "![[Self::#{line}]]"}] of {String?, String})

        notes.blocks.of(note.id)[0].stable_id.should eq(line)
        notes.links_out(note.id).should be_empty
      end
    end

    it "drops the host's edge when the source deletes the embedded line" do
      # The host's body never changes here; only `#resync_embedders!`,
      # run from the SOURCE's write, can see the line go.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source", body: "alpha\nbeta")
        ids = notes.blocks.of(source.id).map(&.stable_id)
        host = notes.create(nil, "Host", body: "![[Source::#{ids[1]}]]")
        notes.backlinks(source.id).map(&.title).should eq(["Host"])

        notes.set_body_lines(source.id, [{ids[0], "alpha"}] of {String?, String})

        notes.backlinks(source.id).should be_empty
        notes.links_out(host.id).should be_empty
      end
    end

    it "keeps the host's edge when the source's write leaves the line" do
      # The control for the example above: the same write shape, touching
      # the OTHER line, so a re-sync that dropped every embed edge on any
      # source write would fail here.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source", body: "alpha\nbeta")
        ids = notes.blocks.of(source.id).map(&.stable_id)
        host = notes.create(nil, "Host", body: "![[Source::#{ids[1]}]]")

        notes.set_body_lines(source.id, [{ids[0], "alpha, edited"}, {ids[1], "beta"}] of {String?, String})

        notes.blocks.of(source.id).map(&.stable_id).should eq(ids)
        notes.backlinks(source.id).map(&.title).should eq(["Host"])
        notes.links_out(host.id).map(&.title).should eq(["Source"])
      end
    end

    it "drops the edge when an opaque write re-mints the embedded line" do
      # `#set_body` re-mints a changed line's id (blocks.cr's
      # `#replace_all`); the plan's accepted risk is that the embed then
      # dangles, and its edge has to go with it.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source", body: "alpha\nbeta")
        line = notes.blocks.of(source.id)[1].stable_id
        notes.create(nil, "Host", body: "![[Source::#{line}]]")

        notes.set_body(source.id, "alpha\nbeta, rewritten")

        notes.blocks.find(line).should be_nil
        notes.backlinks(source.id).should be_empty
      end
    end

    it "does not recurse when two notes embed each other" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        a = notes.create(nil, "A", body: "alpha")
        b = notes.create(nil, "B", body: "beta")
        a_line = notes.blocks.of(a.id)[0].stable_id
        b_line = notes.blocks.of(b.id)[0].stable_id
        notes.set_body_lines(a.id, [{a_line, "alpha"}, {nil, "![[B::#{b_line}]]"}] of {String?, String})
        notes.set_body_lines(b.id, [{b_line, "beta"}, {nil, "![[A::#{a_line}]]"}] of {String?, String})

        notes.links_out(a.id).map(&.title).should eq(["B"])
        notes.links_out(b.id).map(&.title).should eq(["A"])
      end
    end

    it "leaves #resolve_ref note-only, so nothing follows an embed yet" do
      # The coordinator's Q3 ruling: `#resolve_ref` is what Ctrl+Enter
      # (app.cr `#follow_link_at_caret!`) and a click on a body link
      # (app_body.cr) navigate by. Following an embed is slice 3 and goes
      # to the line; until then a live embed must resolve to nothing
      # there, while the edge resolves through `#resolve_embed`.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source", body: "alpha")
        line = notes.blocks.of(source.id)[0].stable_id
        ref = Burl::WikiLinks.extract("see ![[Source::#{line}]]").first
        ref.transclude.should be_true

        notes.resolve_ref(ref).should be_nil
        notes.resolve_embed(ref).should eq(source.id)
      end
    end

    # #575. `![[Title]]` is not an embed (no line id) and is an ordinary
    # unbound link resolved by title; the binder once gave it a NOTE id,
    # which made it an embed of a line nobody has, and the edge went.
    it "#575, mention it then make it: an unbound ![[Title]] resolves when the title appears" do
      # Arm 1 of the two the seat named. `create` runs
      # `#resync_referrers!("Ideas")`, whose binder is what broke it: at
      # d8dbf08e the host ended with no edge at all.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        host = notes.create(nil, "Host", body: "see ![[Ideas]]")
        notes.links_out(host.id).should be_empty

        ideas = notes.create(nil, "Ideas")

        notes.links_out(host.id).map(&.title).should eq(["Ideas"])
        notes.backlinks(ideas.id).map(&.title).should eq(["Host"])
        notes.find(host.id).not_nil!.body.should eq("see ![[Ideas]]")
      end
    end

    it "#575, the destroyed edge: renaming ANOTHER note to the title keeps the existing row" do
      # Arm 2. Ideas exists, so the unbound `![[Ideas]]` already has its
      # row. Renaming some other note TO "Ideas" fires
      # `#resync_referrers!("Ideas")` and the binder; at d8dbf08e the
      # existing row was deleted. `#resolve_title` takes the oldest note
      # with the title, so the target stays the original Ideas.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        ideas = notes.create(nil, "Ideas")
        host = notes.create(nil, "Host", body: "see ![[Ideas]]")
        notes.links_out(host.id).map(&.id).should eq([ideas.id])

        other = notes.create(nil, "Other")
        notes.rename(other.id, "Ideas")

        notes.links_out(host.id).map(&.id).should eq([ideas.id])
        notes.find(host.id).not_nil!.body.should eq("see ![[Ideas]]")
      end
    end
  end
end
