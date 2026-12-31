require "./spec_helper"
require "../src/burl_ui/footer"

# The footer bar's text, specced rather than only photographed.
#
# Two of the four save states below cannot be reached through the running
# app at all (`Burl::Database.create` writes the file before it returns,
# `.open` refuses a path that isn't there), so no render scenario can
# assert them and this file is the only place they are checked. See
# `Burl::UI::Footer.save_state`'s own comment.
describe Burl::UI::Footer do
  describe ".file_details" do
    it "names the file, its size and its note count" do
      Burl::UI::Footer.file_details("research.burl", 4_404_019_i64, 412_i64)
        .should eq("research.burl - 4.2 MB - 412 notes")
    end

    it "says so when there is no file behind the database" do
      Burl::UI::Footer.file_details(nil, nil, 0_i64).should eq("no file - in-memory")
      # A name with no size is the same case: whatever it is, it isn't a
      # file this can report a size for.
      Burl::UI::Footer.file_details("x.burl", nil, 3_i64).should eq("no file - in-memory")
    end

    it "does not pluralise a single note" do
      Burl::UI::Footer.file_details("a.burl", 100_i64, 1_i64).should eq("a.burl - 100 B - 1 note")
    end

    # #230. This zone is the only thing that tells a database carrying a
    # stranded conflict queue apart from one that has never been drained
    # into. Before this it said exactly the same words for both, which is
    # the half of that ticket no menu entry can fix -- an entry nobody
    # has a reason to go looking for is still unreachable in practice.
    it "names a queued conflict count as a fourth field" do
      Burl::UI::Footer.file_details("a.burl", 100_i64, 2_i64, 3)
        .should eq("a.burl - 100 B - 2 notes - 3 conflicts")
    end

    it "does not pluralise a single conflict" do
      Burl::UI::Footer.file_details("a.burl", 100_i64, 2_i64, 1)
        .should eq("a.burl - 100 B - 2 notes - 1 conflict")
    end

    # Absent, not `0 conflicts`: almost every session has never drained
    # anything, and a zero permanently parked in the footer is furniture
    # rather than information.
    it "says nothing at all when the queue is empty" do
      Burl::UI::Footer.file_details("a.burl", 100_i64, 2_i64, 0)
        .should eq("a.burl - 100 B - 2 notes")
      # ...and the default argument is that same reading, so a caller
      # with no queue to report writes nothing.
      Burl::UI::Footer.file_details("a.burl", 100_i64, 2_i64)
        .should eq("a.burl - 100 B - 2 notes")
    end

    # A database with no file behind it reports no fields at all, and
    # that stays true with a count in hand: the "no file" reading is
    # about the whole zone, not about which fields it would have had.
    it "still reports no file even with conflicts queued" do
      Burl::UI::Footer.file_details(nil, nil, 0_i64, 2).should eq("no file - in-memory")
    end

    # Plan 185 S2a: remarked lines, file-wide, last -- after the two
    # fields that are owed an answer, since a remark is not.
    it "names remarked lines as the last field, after both queues" do
      Burl::UI::Footer.file_details("a.burl", 100_i64, 2_i64, 3, 2)
        .should eq("a.burl - 100 B - 2 notes - 3 conflicts - 2 remarked lines")
    end

    it "does not pluralise a single remarked line, and says nothing for none" do
      Burl::UI::Footer.file_details("a.burl", 100_i64, 2_i64, remarked_lines: 1)
        .should eq("a.burl - 100 B - 2 notes - 1 remarked line")
      Burl::UI::Footer.file_details("a.burl", 100_i64, 2_i64, remarked_lines: 0)
        .should eq("a.burl - 100 B - 2 notes")
    end
  end

  describe ".conflict_count" do
    it "pluralises the way a note count does" do
      Burl::UI::Footer.conflict_count(0).should eq("0 conflicts")
      Burl::UI::Footer.conflict_count(1).should eq("1 conflict")
      Burl::UI::Footer.conflict_count(9).should eq("9 conflicts")
    end
  end

  describe ".copy_carries" do
    it "is empty when a copy carries neither conflicts nor shortcuts" do
      Burl::UI::Footer.copy_carries(0, 0).should eq("")
    end

    it "names open conflicts and shortcuts, each pluralised" do
      Burl::UI::Footer.copy_carries(1, 0).should eq(", including 1 open conflict")
      Burl::UI::Footer.copy_carries(0, 1).should eq("; 1 shortcut stays on this machine")
      Burl::UI::Footer.copy_carries(3, 2).should eq(", including 3 open conflicts; 2 shortcuts stay on this machine")
    end

    it "separates thousands, as the frames drew them" do
      Burl::UI::Footer.copy_carries(1248, 37).should eq(", including 1,248 open conflicts; 37 shortcuts stay on this machine")
    end
  end

  describe ".human_size" do
    it "reports bytes below a kilobyte without a decimal" do
      Burl::UI::Footer.human_size(0_i64).should eq("0 B")
      Burl::UI::Footer.human_size(1023_i64).should eq("1023 B")
    end

    it "steps up through KB, MB and GB at binary boundaries" do
      Burl::UI::Footer.human_size(1024_i64).should eq("1.0 KB")
      Burl::UI::Footer.human_size(20_480_i64).should eq("20.0 KB")
      Burl::UI::Footer.human_size(1024_i64 * 1024).should eq("1.0 MB")
      Burl::UI::Footer.human_size(1024_i64 * 1024 * 1024).should eq("1.0 GB")
    end
  end

  describe ".save_state" do
    it "reports a save in flight, with the size being written" do
      Burl::UI::Footer.save_state(writing: true, dirty: true, on_disk: true,
        size_bytes: 4_404_019_i64, seconds_to_save: 0.0, saved_at: "14:32")
        .should eq("writing 4.2 MB...")
    end

    it "reports a database that has never been written, over everything else" do
      Burl::UI::Footer.save_state(writing: false, dirty: true, on_disk: false,
        size_bytes: nil, seconds_to_save: 3.0, saved_at: nil)
        .should eq("unsaved -- never written")
    end

    it "still says never-written for a clean database with no file" do
      # The file deleted out from under a running app: nothing is
      # pending, and nothing is on disk either. "saved" would be a lie.
      Burl::UI::Footer.save_state(writing: false, dirty: false, on_disk: false,
        size_bytes: nil, seconds_to_save: 0.0, saved_at: "14:32")
        .should eq("unsaved -- never written")
    end

    it "counts down to the next autosave while edits are pending" do
      Burl::UI::Footer.save_state(writing: false, dirty: true, on_disk: true,
        size_bytes: 1024_i64, seconds_to_save: 4.95, saved_at: "14:32")
        .should eq("unsaved - autosave in 5s")
    end

    it "rounds the countdown up, so it never claims a shorter wait than remains" do
      Burl::UI::Footer.save_state(writing: false, dirty: true, on_disk: true,
        size_bytes: 1024_i64, seconds_to_save: 0.2, saved_at: nil)
        .should eq("unsaved - autosave in 1s")
    end

    it "reports the time of the last save when everything is on disk" do
      Burl::UI::Footer.save_state(writing: false, dirty: false, on_disk: true,
        size_bytes: 1024_i64, seconds_to_save: 0.0, saved_at: "14:32")
        .should eq("saved 14:32")
    end

    it "omits the time when nothing has been saved this session" do
      Burl::UI::Footer.save_state(writing: false, dirty: false, on_disk: true,
        size_bytes: 1024_i64, seconds_to_save: 0.0, saved_at: nil)
        .should eq("saved")
    end
  end

  describe ".drag_status" do
    it "names the dragged note, its drop parent, and the way out" do
      Burl::UI::Footer.drag_status("Backup strategy", "burl")
        .should eq(%(move "Backup strategy" -> burl - esc cancels))
    end

    it "calls a top-level drop 'root', since there is no parent to name" do
      Burl::UI::Footer.drag_status("Backup strategy", nil)
        .should eq(%(move "Backup strategy" -> root - esc cancels))
    end
  end

  describe ".linked_notes" do
    it "names how many notes were just linked, and to what" do
      Burl::UI::Footer.linked_notes(3, "Ideas")
        .should eq(%(linked 3 notes to "Ideas"))
    end

    it "says 'note' for one, the same way the file details do" do
      Burl::UI::Footer.linked_notes(1, "Ideas")
        .should eq(%(linked 1 note to "Ideas"))
    end
  end

  # Ticket #154's acknowledgement. The clipboard leaves no other mark on
  # screen, so this string is the entire difference between the menu
  # entry working and the menu entry doing nothing.
  describe ".copied_note_ref" do
    it "names the note it copied and the id it copied" do
      Burl::UI::Footer.copied_note_ref(2_i64, "Getting started")
        .should eq(%(copied reference to "Getting started" - note 2))
    end

    # The separator is `SEPARATOR`, not `DASH`: the id is a second field
    # of the same message, not a qualifier on a state, which is the
    # distinction those two constants exist to keep (see `.save_state`'s
    # `unsaved -- never written`).
    it "separates the id as a field rather than as a qualifier" do
      Burl::UI::Footer.copied_note_ref(41_i64, "x")
        .should contain(Burl::UI::Footer::SEPARATOR)
      Burl::UI::Footer.copied_note_ref(41_i64, "x")
        .should_not contain(Burl::UI::Footer::DASH)
    end
  end

  # #481's other branch. The pair matters more than either message: the
  # clipboard is invisible, `Copy reference >` now writes two different
  # things, and the acknowledgement is the only thing on screen that
  # says which one ran.
  describe ".copied_note_link" do
    it "says link where the other says reference" do
      Burl::UI::Footer.copied_note_link(2_i64, "Getting started")
        .should eq(%(copied link to "Getting started" - note 2))
    end

    # The property, rather than two example strings that happen to
    # differ: a person who picked the wrong branch finds out from this
    # word and from nothing else, so the two messages must never
    # converge. A future edit that made both say "copied reference"
    # would leave both specs above passing.
    it "never reads the same as the reference message" do
      Burl::UI::Footer.copied_note_link(2_i64, "Getting started")
        .should_not eq(Burl::UI::Footer.copied_note_ref(2_i64, "Getting started"))
    end

    # It names the id, not the `stable_id` the link actually carries --
    # 32 hex characters would crowd out the title and could not be
    # truncated, since every character of an identity is load-bearing.
    # What was copied is on the clipboard; this says which note.
    it "names the readable id rather than the identity in the URL" do
      Burl::UI::Footer.copied_note_link(2_i64, "Getting started")
        .should contain("note 2")
    end
  end

  # Plan 285 (burl-ff's R1): an attach or drop on a read-only note.
  describe ".attach_refused" do
    it "names the file, the note, and the chip's own word" do
      Burl::UI::Footer.attach_refused("wide-card.png", "Retired handoff")
        .should eq(%(could not attach "wide-card.png" - "Retired handoff" is read-only))
    end

    it "says read-only in the chip's spelling" do
      Burl::UI::Footer.attach_refused("a", "b").should end_with(Burl::UI::Footer::READ_ONLY)
    end
  end

  # Plan 285's read-only slice: every other write an archived note
  # refuses, and a new note inside the Archive.
  describe ".archived_refused" do
    it "names the gesture and the note in attach_refused's shape" do
      Burl::UI::Footer.archived_refused("tick a task", "Retired handoff")
        .should eq(%(could not tick a task - "Retired handoff" is read-only))
    end
  end

  describe ".archived_unsaved" do
    it "says the typing was not saved, why, and where it went" do
      Burl::UI::Footer.archived_unsaved("Live handoff")
        .should eq(%(not saved: "Live handoff" was archived - your text is on the clipboard))
    end

    it "names the recovered folder when the text was kept there too (BUG REFUSEDKEEP)" do
      Burl::UI::Footer.archived_unsaved("Live handoff", "~/.local/state/burl/recovered")
        .should eq(%(not saved: "Live handoff" was archived - your text is on the clipboard and in ~/.local/state/burl/recovered))
    end
  end

  describe ".archive_create_refused" do
    it "names the Archive and the way in" do
      text = Burl::UI::Footer.archive_create_refused
      text.should start_with("could not create a note - ")
      text.should contain("inside the Archive")
      text.should contain("use Archive")
    end
  end

  # Plan 188 slice 4, `as embed`: frame S4-5's wording.
  describe ".copied_line_ref" do
    it "says a line of the note was copied" do
      Burl::UI::Footer.copied_line_ref(4_i64, "A nested note")
        .should eq(%(copied reference to a line of "A nested note" - note 4))
    end

    # #481's property, for the third branch: each row's acknowledgement
    # is distinct, or the one that ran cannot be told from the footer.
    it "never reads the same as either other copy message" do
      line = Burl::UI::Footer.copied_line_ref(4_i64, "A nested note")
      line.should_not eq(Burl::UI::Footer.copied_note_ref(4_i64, "A nested note"))
      line.should_not eq(Burl::UI::Footer.copied_note_link(4_i64, "A nested note"))
    end
  end

  # #313. The two callers are `App#save_now!` (Ctrl+S) and
  # `App#resolve_current!` (an answer to a merge conflict), which is why
  # the verb is a parameter: one cause, one sentence, two gestures.
  describe ".write_refused" do
    it "names the gesture that did not happen and why" do
      Burl::UI::Footer.write_refused("save")
        .should eq("could not save - another program is writing")
      Burl::UI::Footer.write_refused("resolve")
        .should eq("could not resolve - another program is writing")
    end

    # The same distinction `.copied_note_ref` draws just above, arrived
    # at from the other side: the cause is a second *field* of the
    # message rather than a qualifier on a state, so it takes
    # `SEPARATOR`.
    it "separates the cause as a field rather than as a qualifier" do
      Burl::UI::Footer.write_refused("save")
        .should contain(Burl::UI::Footer::SEPARATOR)
      Burl::UI::Footer.write_refused("save")
        .should_not contain(Burl::UI::Footer::DASH)
    end

    # The font atlas is raylib's 95-glyph ASCII set and anything outside
    # it draws as a tofu box -- the rule this whole module is written to,
    # and half the reason SQLite's own `database is locked` was not
    # simply passed through to the user.
    it "stays inside the font atlas" do
      Burl::UI::Footer.write_refused("resolve").each_char do |c|
        c.ord.should be < 128
      end
    end
  end

  # #394, ADR-0034 §6's 2026-09-06 amendment: the file zone's state while
  # `Burl::Serve::Host` is up.
  describe ".serving_status" do
    it "names the address, the code and how long it has left" do
      Burl::UI::Footer.serving_status("127.0.0.1", 7373, "482913", 18)
        .should eq("serving 127.0.0.1:7373 - code 482913 (18s)")
    end

    it "has no code while none shows" do
      Burl::UI::Footer.serving_status("127.0.0.1", 7373).should eq("serving 127.0.0.1:7373")
    end

    # The address says whether the network can reach it, and the Serve
    # panel says what is not encrypted (Paul, REVIEW 2916).
    it "says nothing more at an address the network can reach" do
      Burl::UI::Footer.serving_status("192.168.1.5", 7373, "482913", 18)
        .should eq("serving 192.168.1.5:7373 - code 482913 (18s)")
    end

    it "stays inside the font atlas" do
      Burl::UI::Footer.serving_status("192.168.1.5", 7373, "482913", 18).each_char do |c|
        c.ord.should be < 128
      end
    end
  end

  # #333, ADR-0037: the acknowledgement for clicking an attachment whose
  # handle is in this `.burl` and whose bytes are not.
  describe ".stripped_export" do
    it "names the file, what was left behind, and both file sizes" do
      Burl::UI::Footer.stripped_export("notes-light.burl",
        attachments: 2, named_bytes: 40_000_i64, collapsed: 0, renamed: 0,
        was_bytes: 268_390_i64, now_bytes: 232_448_i64)
        .should eq("wrote notes-light.burl - 2 attachments left behind (39.1 KB) - 262.1 KB -> 227.0 KB")
    end

    # ADR-0037 SS3 and #333's measurement, which is the entire reason
    # this method takes two `File.size` results instead of
    # `Strip::Report#bytes`. A 40 KB highly compressible attachment
    # occupies a few hundred bytes in `sqlar`, and the `files` and
    # `note_files` rows minted in its place cost whole pages -- so the
    # stored size that left is not the saving, and can be tens of KB
    # while the file is byte-for-byte the size it was.
    #
    # A footer that computed a saving would have printed one here. This
    # one prints the two measurements and lets them be equal.
    it "shows an unchanged size rather than a saving that did not happen" do
      message = Burl::UI::Footer.stripped_export("light.burl",
        attachments: 1, named_bytes: 40_000_i64, collapsed: 0, renamed: 0,
        was_bytes: 268_390_i64, now_bytes: 268_390_i64)
      message.should contain("262.1 KB -> 262.1 KB")
      message.should_not contain("saved")
      message.should_not contain("smaller")
    end

    # `App#db_file_size` is nilable and so is this: a session launched
    # with no path is a real, usable, never-written database
    # (`Database.in_memory`), and it can publish a stripped copy of
    # itself. There is no "before" to measure, and inventing a zero
    # would claim the copy was written out of nothing.
    it "reports only the written size when the source was never on disk" do
      Burl::UI::Footer.stripped_export("light.burl",
        attachments: 0, named_bytes: 0_i64, collapsed: 0, renamed: 0,
        was_bytes: nil, now_bytes: 226_918_i64)
        .should eq("wrote light.burl - 0 attachments left behind (0 B) - 221.6 KB")
    end

    # ADR-0037 SS7: byte-identical content under two filenames on one
    # note collapses to one attachment, because `note_files` is keyed
    # `(note_id, file_id, role)`. Counted rather than refused -- nothing
    # is lost from the source -- and said out loud when it happens.
    it "names a collapse when there was one" do
      Burl::UI::Footer.stripped_export("light.burl",
        attachments: 3, named_bytes: 1_024_i64, collapsed: 1, renamed: 0,
        was_bytes: 2_048_i64, now_bytes: 2_048_i64)
        .should end_with("1 collapsed")
    end

    # ...and does not carry a field saying "0" of something most people
    # will never meet, which would cost the tail of every other message
    # in a zone `App#draw_footer` truncates.
    it "says nothing about collapsing when nothing collapsed" do
      Burl::UI::Footer.stripped_export("light.burl",
        attachments: 3, named_bytes: 1_024_i64, collapsed: 0, renamed: 0,
        was_bytes: 2_048_i64, now_bytes: 2_048_i64)
        .should_not contain("collapsed")
    end

    # #418 (a), ADR-0038 SS3: across notes, identical bytes under two
    # names come out under one, since `note_files` has no filename.
    # Counted beside the collapse, and said when it happens.
    it "names a rename when there was one, after a collapse" do
      Burl::UI::Footer.stripped_export("light.burl",
        attachments: 3, named_bytes: 1_024_i64, collapsed: 1, renamed: 1,
        was_bytes: 2_048_i64, now_bytes: 2_048_i64)
        .should end_with("1 collapsed - 1 renamed")
    end

    it "says nothing about renaming when nothing was renamed" do
      Burl::UI::Footer.stripped_export("light.burl",
        attachments: 3, named_bytes: 1_024_i64, collapsed: 1, renamed: 0,
        was_bytes: 2_048_i64, now_bytes: 2_048_i64)
        .should_not contain("renamed")
    end

    # Field order is priority order, because the zone truncates tail
    # first: that the write happened, then how much is now out of
    # reach, then the sizes.
    it "leads with the write and the count, which is what survives a truncation" do
      Burl::UI::Footer.stripped_export("light.burl",
        attachments: 2, named_bytes: 1_024_i64, collapsed: 0, renamed: 0,
        was_bytes: 2_048_i64, now_bytes: 2_048_i64)
        .should start_with("wrote light.burl - 2 attachments left behind")
    end
  end

  describe ".attachment_count" do
    it "singularises one" do
      Burl::UI::Footer.attachment_count(1).should eq("1 attachment")
    end

    it "pluralises none and many" do
      Burl::UI::Footer.attachment_count(0).should eq("0 attachments")
      Burl::UI::Footer.attachment_count(7).should eq("7 attachments")
    end
  end

  describe ".attachment_absent" do
    it "names the file and says why, because the first half alone reads as damage" do
      Burl::UI::Footer.attachment_absent("slides.pdf")
        .should eq(%("slides.pdf" is absent - this copy was exported without attachment bytes))
    end

    # The whole design of this message. `"slides.pdf" is absent` on its
    # own says something went wrong; nothing did, and the second clause
    # is what turns it into a fact about how this copy was made -- as
    # well as pointing at the file to open instead.
    it "says the copy was exported that way rather than only that the bytes are gone" do
      message = Burl::UI::Footer.attachment_absent("slides.pdf")
      message.should contain("exported")
      message.should_not contain("missing")
      message.should_not contain("error")
    end

    # `.write_refused`'s distinction, arrived at the same way: the cause
    # is a second *field* of the message rather than a qualifier on a
    # state, so it takes `SEPARATOR`.
    it "separates the cause as a field rather than as a qualifier" do
      Burl::UI::Footer.attachment_absent("a.pdf").should contain(Burl::UI::Footer::SEPARATOR)
      Burl::UI::Footer.attachment_absent("a.pdf").should_not contain(Burl::UI::Footer::DASH)
    end

    it "stays inside the font atlas" do
      Burl::UI::Footer.attachment_absent("slides.pdf").each_char { |c| c.ord.should be < 128 }
    end
  end

  describe ".attachment_name_not_allowed" do
    it "names the file and says it is not allowed" do
      Burl::UI::Footer.attachment_name_not_allowed("../x")
        .should eq(%(not opening "../x" - its name is not allowed))
    end
  end

  describe ".chips" do
    it "lights the tree chip and shows src beside it" do
      Burl::UI::Footer.chips(Burl::UI::Footer::NAV)
        .should eq([{"nav", true}, {"src", false}])
    end

    it "lights src and falls the tree chip back to nav" do
      Burl::UI::Footer.chips(Burl::UI::Footer::SRC)
        .should eq([{"nav", false}, {"src", true}])
    end

    it "replaces the tree chip during a drag, keeping it lit" do
      Burl::UI::Footer.chips(Burl::UI::Footer::MOVE)
        .should eq([{"move", true}, {"src", false}])
    end

    it "handles a chip no mode maps to yet, which is how find lands here" do
      Burl::UI::Footer.chips(Burl::UI::Footer::FIND)
        .should eq([{"find", true}, {"src", false}])
    end
  end

  # Note 866: only the reason is cut, and the words either side of it
  # stay whole.
  describe ".held_failed" do
    mono = ->(s : String) { s.size }
    head = Burl::UI::Footer::HELD_FAILED_HEAD
    tail = Burl::UI::Footer::HELD_FAILED_TAIL

    it "draws the whole line when it fits" do
      Burl::UI::Footer.held_failed("disk I/O error", 200) { |s| mono.call(s) }
        .should eq("couldn't become writable - disk I/O error - reopen to edit")
    end

    it "cuts the reason with .., keeping the words either side whole" do
      max = head.size + "migra..".size + tail.size
      Burl::UI::Footer.held_failed("migration left dangling references", max) { |s| mono.call(s) }
        .should eq("couldn't become writable - migra.. - reopen to edit")
    end

    # burl-coordinator's ruling on 866's Q2 and Q3: "reopen to edit" is
    # never the part that goes.
    it "drops the reason when not one character of it fits" do
      max = head.size + "m..".size + tail.size - 1
      Burl::UI::Footer.held_failed("migration left dangling references", max) { |s| mono.call(s) }
        .should eq("couldn't become writable - reopen to edit")
    end

    it "keeps the line without the reason whole however little room there is" do
      Burl::UI::Footer.held_failed("disk I/O error", -40) { |s| mono.call(s) }
        .should eq("couldn't become writable - reopen to edit")
    end
  end

  describe ".shorten_middle" do
    it "keeps both ends of a text that does not fit, and a text that does whole" do
      wide = ->(s : String) { s.size }
      Burl::UI::Footer.shorten_middle("burl.example.com", 16, &wide).should eq("burl.example.com")
      Burl::UI::Footer.shorten_middle("burl.example.com", 15, &wide).should eq("burl.ex..le.com")
      Burl::UI::Footer.shorten_middle("burl.example.com", 8, &wide).should eq("bur..com")
      Burl::UI::Footer.shorten_middle("burl.example.com", 1, &wide).should eq("b..")
    end
  end

  describe ".truncate" do
    # A stand-in for `App#measure_text` -- proportional on purpose (an
    # 'i' is narrower than everything else), so a spec that passed only
    # for a fixed-width measure would fail here.
    measure = ->(s : String) { s.chars.sum { |c| c == 'i' ? 2 : 6 } }

    it "leaves text that already fits alone" do
      Burl::UI::Footer.truncate("abc", 100) { |s| measure.call(s) }.should eq("abc")
    end

    it "cuts until it fits, marking the cut" do
      # "abcdef" measures 36; at 30 the widest that fits is "abcd.." (36
      # again -- no) then "abc.." (30).
      Burl::UI::Footer.truncate("abcdef", 30) { |s| measure.call(s) }.should eq("abc..")
    end

    it "gives up on an impossibly narrow budget rather than looping" do
      Burl::UI::Footer.truncate("abcdef", 1) { |s| measure.call(s) }.should eq("")
    end

    # A budget that fits the ellipsis and nothing else still gives up
    # (#532's mutation run, `footer.cr:558`).
    #
    # **The example above cannot make this claim and that is why it is
    # here.** The loop's guard is `while n > 0`; widen it to `n >= 0`
    # and one more candidate is tried, `text[0, 0] + ".."`, which is
    # `".."` and carries no text at all. At the budget of 1 above both
    # versions answer `""` -- `".."` measures 12 -- so the give-up
    # example passes identically either way and says nothing about
    # where the loop stops.
    #
    # At 12 they part: `"a.."` is 18 and does not fit, so the correct
    # answer is `""`, while a loop that ran to `n == 0` would return a
    # bare `".."`. **An ellipsis on its own is not a truncation of
    # anything** -- it occupies the slot and names nothing -- which is
    # the behaviour this pins and the reason the guard is `> 0`.
    #
    # Budgets 12 through 17 all separate them; 12 is the boundary
    # itself, where `".."` fits exactly.
    it "returns nothing rather than a bare ellipsis when only the ellipsis fits" do
      measure.call("..").should eq(12)
      measure.call("a..").should eq(18)
      Burl::UI::Footer.truncate("abcdef", 12) { |s| measure.call(s) }.should eq("")
    end
  end

  # #466: the refusal labels' ladder. `.truncate` is right for a row
  # that is one thing and wrong for a message whose whole job is to be
  # read -- `Too n..` is not a shorter way of saying "too narrow", it is
  # a string a reader cannot tell from the view having failed to draw.
  describe ".first_fitting" do
    # `.truncate`'s stand-in, unchanged, so the three read as one
    # measuring convention: six pixels a character and two for an 'i'.
    measure = ->(s : String) { s.chars.sum { |c| c == 'i' ? 2 : 6 } }

    it "takes the longest rung when it fits" do
      Burl::UI::Footer.first_fitting({"Too narrow", "Widen", "!"}, 100) { |s| measure.call(s) }
        .should eq("Too narrow")
    end

    # The case the ticket is about: the reader gets a whole message
    # rather than `Too n..`, which says nothing about what to do.
    #
    # **The budget here is the stand-in's, not a pixel count from the
    # app**, and the difference is not pedantry. `Narrow` was the rung
    # this ladder was first written with, and it is *wider* than
    # `Too n..` in the real font -- six letterforms against a string
    # carrying a space and two periods -- so it could not be drawn at
    # the one width that needs it. A spec measuring six pixels a
    # character cannot find that, and did not; `matrix-too-narrow` did.
    # What this file owns is the selection rule, and what the render
    # corpus owns is which rung fits.
    it "drops to a shorter whole message rather than cutting the longest" do
      Burl::UI::Footer.first_fitting({"Too narrow", "Widen", "!"}, 50) { |s| measure.call(s) }
        .should eq("Widen")
    end

    it "reaches the last rung when nothing else fits" do
      Burl::UI::Footer.first_fitting({"Too narrow", "Widen", "!"}, 10) { |s| measure.call(s) }
        .should eq("!")
    end

    # Not a truncation of the last rung: a cut glyph is not a message,
    # and the body region is declared at `@body_pane_width`, so ink
    # wider than the budget is ink outside a declared region.
    it "draws nothing rather than cutting the last rung" do
      Burl::UI::Footer.first_fitting({"Too narrow", "Widen", "!"}, 1) { |s| measure.call(s) }
        .should eq("")
    end

    # The property that makes the ladder worth having: no rung it can
    # ever return carries `..`, at any width. A rung that did would be
    # the ambiguity this method exists to remove, reintroduced by
    # somebody adding a rung rather than by `.truncate`.
    it "never returns a string marked as cut, at any width" do
      (0..120).each do |w|
        Burl::UI::Footer.first_fitting({"Too narrow", "Widen", "!"}, w) { |s| measure.call(s) }
          .should_not contain("..")
      end
    end

    # And it never overflows: what it returns fits the budget it was
    # given, or is empty. This is the half `.truncate` also promises and
    # the half the render manifest depends on.
    it "returns nothing wider than the budget" do
      (0..120).each do |w|
        drawn = Burl::UI::Footer.first_fitting({"Too narrow", "Widen", "!"}, w) { |s| measure.call(s) }
        measure.call(drawn).should be <= w unless drawn.empty?
      end
    end
  end

  # #378 lifted this out of `App#browse_hint_lines`, where it had been
  # the app's only word wrap, so that the conflict resolver's refusal
  # could use it rather than grow a second copy beside it. Specced here
  # for the first time as a result: it had never been reachable without
  # a window.
  describe ".wrap" do
    # `.truncate`'s stand-in, unchanged, so the two read as one
    # measuring convention: six pixels a character and two for an 'i'.
    measure = ->(s : String) { s.chars.sum { |c| c == 'i' ? 2 : 6 } }

    it "returns one line when the whole string fits" do
      Burl::UI::Footer.wrap("one two", 100, 3) { |s| measure.call(s) }
        .should eq(["one two"])
    end

    it "breaks on spaces at the last word that fits" do
      # 30px is five characters, so "one two" (42) does not fit and
      # "one" (18) does.
      Burl::UI::Footer.wrap("one two three", 30, 5) { |s| measure.call(s) }
        .should eq(["one", "two", "three"])
    end

    # The property both callers depend on and neither states out loud: a
    # word wider than the whole column goes on a line of its own rather
    # than costing an empty line above it or looping forever. That is
    # what the `current.empty?` arm is for, and a 32-hex stable id in a
    # narrow panel is a real caller of it.
    it "keeps a word too wide for the column on its own line" do
      Burl::UI::Footer.wrap("a wwwwwwwwww b", 20, 5) { |s| measure.call(s) }
        .should eq(["a", "wwwwwwwwww", "b"])
    end

    # The cap, and the reason both callers report the whole string
    # beside the drawn lines: everything past it is folded into the last
    # line and cut there, which is invisible in a well-formed array.
    it "folds everything past the cap into the last line and truncates it" do
      lines = Burl::UI::Footer.wrap("one two three four five", 30, 2) { |s| measure.call(s) }
      lines.size.should eq(2)
      lines.first.should eq("one")
      lines.last.should end_with("..")
      # ...and the fold is what makes the loss detectable at all: the
      # drawn text is a strict prefix-with-a-tail of the sentence, so
      # rejoining the lines cannot reproduce it. This is exactly the
      # comparison `rules.cr` makes for the file browser's hint and for
      # the conflict refusal.
      lines.join(" ").should_not eq("one two three four five")
    end

    # The file browser's opt-in (plan note 284, slice 4): File > Open's
    # refusal named a long path, and "its own line" meant a line that ran
    # past the panel's right edge.
    it "breaks a word too wide for the column at the edge when asked to" do
      lines = Burl::UI::Footer.wrap("a wwwwwwwwww b", 20, 5, break_words: true) { |s| measure.call(s) }
      # 20px is three characters. The word's last "w" then shares a line
      # with "b", which is ordinary greedy wrapping resuming.
      lines.should eq(["a", "www", "www", "www", "w b"])
      lines.each { |line| measure.call(line).should be <= 20 }
      # Nothing is lost: `rules.cr`'s hint comparison, whitespace removed.
      lines.join.gsub(/\s+/, "").should eq("a#{"w" * 10}b")
    end

    it "does not touch a string that fits inside the cap" do
      Burl::UI::Footer.wrap("one two", 30, 2) { |s| measure.call(s) }
        .should eq(["one", "two"])
    end
  end
end

describe "Burl::UI::Footer.truncate at the exact width" do
  it "leaves a text exactly as wide as its room alone" do
    # Three letters at 6 each.
    Burl::UI::Footer.truncate("abc", 18) { |s| s.size * 6 }.should eq("abc")
  end
end
