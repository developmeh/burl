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
  end

  describe ".conflict_count" do
    it "pluralises the way a note count does" do
      Burl::UI::Footer.conflict_count(0).should eq("0 conflicts")
      Burl::UI::Footer.conflict_count(1).should eq("1 conflict")
      Burl::UI::Footer.conflict_count(9).should eq("9 conflicts")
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

  # #333, ADR-0037: the acknowledgement for clicking an attachment whose
  # handle is in this `.burl` and whose bytes are not.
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
  end
end
