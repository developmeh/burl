# D2 spike: no `.burl` picker yet (that's later UI work), so `ui.cr` seeds
# a small demo tree on first run rather than starting from nothing.
#
# Two of these notes are also the fixtures the render harness's structural
# view scenarios (Item 3b) are written against. They are *existing* notes
# given real bodies rather than new rows appended to the tree, and that is
# deliberate: every `expect/*.rules` file asserts a row count and most
# assert row indices, so a seventh note would have rewritten a dozen
# expectation files and re-recorded two dozen goldens to prove one
# rendering change. Giving an already-empty body some content touches only
# the scenarios that actually select that note.

# `A nested note` (id 4) -- the markdown fixture. A heading, a paragraph
# carrying both kinds of emphasis and an inline code span, a bulleted list
# with one level of nesting, and a fenced code block: the five shapes
# `App#append_block` has dedicated treatments for, in one body, so a
# single scenario photographs all of them.
MARKDOWN_DEMO_BODY = <<-MD
  # A nested note

  Depth 2, with a **bold** claim, an *italic* aside, and some `inline` code.
  It also points at [[Getting started]], which is what gives D7 a link to
  draw, to list and to follow.

  - first item
  - second item
    - a nested one

  ```crystal
  puts "hello"
  ```
  MD

# `Second root note` (id 6) -- the todo.txt fixture. One task of each
# shape `Todotxt::TodoLine` can carry: a prioritised one, a completed one
# (with a completion date, which since #175 the parser keeps rather than
# strips -- the *view* still does not draw it), and plain ones with
# +project and @context tags in mid-sentence position rather than tidily
# at the end, which is where they actually turn up.
TODOTXT_DEMO_BODY = <<-TXT
  (A) Call Mom @phone +family
  x 2026-08-01 Buy milk @errands
  Write the +burl design addendum @desk, see [[Getting started]]
  (B) Review the render goldens +burl
  TXT

# `Another one` (id 5) -- the richtext fixture, and the only note whose
# `rich_spans` column is non-NULL. Seeded here as literal JSON rather
# than through any user-facing flow because there *is* no user-facing
# way to make a note richtext yet (format switching is deliberately not
# part of this item); the toolbar can only style a note that already is
# one.
#
# Offsets are half-open character offsets into RICHTEXT_DEMO_BODY, and
# they were computed from that string rather than counted by eye:
# "Bold" [0,4), "italic" [6,12), "coloured" [18,26), and -- the one that
# earns its place -- "beside" [38,44), which lives on the *third* line.
# A span past a newline is what proves `App#body_offset_of` counts the
# newline characters the editor's line array doesn't hold, and a fixture
# whose spans were all on line one would have looked identical whether
# that arithmetic was right or wrong.
#
# The colours are `App::RICH_RED` and `App::RICH_BLUE` by value, which
# are raylib's own RED and BLUE -- so this note also shows what the two
# swatch buttons produce, side by side with what B and I produce.
RICHTEXT_DEMO_BODY = <<-TXT
  Bold, italic, and coloured runs

  live beside the plain text, not inside it.
  TXT

# `Second root note` (id 6) -- the attachments fixture, and the only note
# with anything in `sqlar` or `shortcuts`.
#
# Two attachments rather than one, because the CONTEXT column's
# ATTACHMENTS section renders the two *storage shapes* differently and a
# fixture with only one of them would leave the other's row unproven: an
# embedded file shows its real size (`Attachment#size`, straight off
# `sqlar.sz`), and a shortcut -- a path burl recorded rather than a copy
# it made -- has no size at all and shows `(link)` instead.
#
# The embedded one is real text rather than a `"x" * 1300` filler: it is
# passed through `Burl::Attachments#add`, which zlib-compresses it, so a
# blob of repeated bytes would compress to nothing and quietly stop
# exercising the compressed path at a realistic ratio. Its exact length
# is what the render expectations' `1.2 KB` comes from -- edit this
# string and that number moves.
#
# Both are written through `Burl::Attachments`, not as literal INSERTs,
# which is the opposite of the call the `links` rows below make and for
# the opposite reason: there *is* a real API here now (D5 item 1), and
# hand-rolling `sqlar`'s `name`/`sz`/compression conventions in a fixture
# would be a second implementation of the one thing that class exists to
# get right -- including the zlib-vs-raw-deflate distinction that decides
# whether `sqlite3 -A x` can read the result.
ATTACHMENT_DEMO_FILENAME = "outline.md"

ATTACHMENT_DEMO_BODY = <<-MD
  # Release outline

  A working note attached to the demo tree so that burl's own CONTEXT
  column has something real to list. Nothing reads this text -- what it
  is here for is its length, which is what the ATTACHMENTS row's size
  suffix reports back.

  ## Shape

  - one embedded file, stored in `sqlar` (tier 1), compressed with
    zlib so the stock `sqlite3 file.burl -A x` extractor can read it
    back out without burl
  - one shortcut, a bare path with no bytes copied at all, which is
    what the size threshold in Settings chooses for a file too large
    to be worth embedding

  ## Why both

  The two rows look different on purpose. An embedded attachment can
  say how big it is because burl is holding the bytes; a shortcut can
  only say that it is a link, because the file it names lives outside
  the `.burl` and may well have moved since.

  ## Not covered here

  Opening one, removing one, or adding one from the running app: all
  of that is the next item, and none of it is wired to a click yet.
  The rows this note produces are drawn and recorded in the render
  manifest, and that is the whole of what the CONTEXT column promises
  about an attachment today.

  ## Recovering these bytes without burl

      sqlite3 demo.burl -A x
  MD

# The shortcut's path. It does not exist, is never stat'd, and is not
# required to -- `Attachments#add_shortcut` records a path and reads
# nothing, which is exactly the tier's tradeoff (and the reason a
# shortcut can dangle). A path under `/home/you` rather than a real one
# on this machine, so the fixture says the same thing on every machine.
ATTACHMENT_DEMO_SHORTCUT = "/home/you/Documents/talk.pdf"

RICHTEXT_DEMO_SPANS = <<-JSON
  [{"from":0,"to":4,"bold":true},
   {"from":6,"to":12,"italic":true},
   {"from":18,"to":26,"color":[230,41,55]},
   {"from":38,"to":44,"color":[0,121,241]}]
  JSON

# The device this fixture pretends to have been written on.
#
# A literal rather than `Burl::DeviceId.current`, and that is the whole
# point of it: `sort_key` carries a six-character suffix derived from the
# writing device, so seeding with the *real* device id would give this
# fixture different bytes on every machine. Every golden render's footer
# shows the `.burl`'s size in KB, so "different bytes" means "goldens that
# only reproduce on the machine that recorded them".
#
# `stable_id`s are literal for the same reason and one more: they are
# random by construction, so a generated one would move the file size on
# every single run, not merely between machines.
DEMO_DEVICE_ID = "burl-demo-fixture"

# Sibling keys, in the order the tree draws them. Two roots (1, 6), two
# children of Welcome (2, 3), two children of Examples (4, 5) — so three
# independent sibling groups, each needing only a first and a second key.
#
# `V` and `W` are what `Burl::SortKey` produces for "the first note in an
# empty group" and "one past it": the middle digit of the alphabet, then
# the next one along. `demo_seed_spec.cr` asserts these are exactly what
# the generator would return, so a change to the encoding fails a spec
# instead of quietly reordering the demo tree.
DEMO_SORT_KEY_FIRST  = "V" + Burl::SortKey.suffix_for(DEMO_DEVICE_ID)
DEMO_SORT_KEY_SECOND = "W" + Burl::SortKey.suffix_for(DEMO_DEVICE_ID)

# Fixed identities for the six demo notes (ADR-0016 part 1): 32 lowercase
# hex characters each, the same rendering `Notes.new_stable_id` produces.
# Hand-written, sequential and obviously fake, because a fixture's
# identity should be recognisable in a debugger.
DEMO_STABLE_IDS = {
  1 => "0de00000000000000000000000000001",
  2 => "0de00000000000000000000000000002",
  3 => "0de00000000000000000000000000003",
  4 => "0de00000000000000000000000000004",
  5 => "0de00000000000000000000000000005",
  6 => "0de00000000000000000000000000006",
}

def seed_demo(db : Burl::Database)
  sql = db.db
  first = DEMO_SORT_KEY_FIRST
  second = DEMO_SORT_KEY_SECOND
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body, stable_id) VALUES (1, NULL, :key, 'Welcome', 'Start here.', :stable_id)",
    first, DEMO_STABLE_IDS[1]
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body, stable_id) VALUES (2, 1, :key, 'Getting started', 'D2 tree spike.', :stable_id)",
    first, DEMO_STABLE_IDS[2]
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body, stable_id) VALUES (3, 1, :key, 'Examples', '', :stable_id)",
    second, DEMO_STABLE_IDS[3]
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body, format, stable_id) VALUES (4, 3, :key, 'A nested note', :body, 'markdown', :stable_id)",
    first, MARKDOWN_DEMO_BODY, DEMO_STABLE_IDS[4]
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body, format, rich_spans, stable_id) VALUES (5, 3, :key, 'Another one', :body, 'richtext', :spans, :stable_id)",
    second, RICHTEXT_DEMO_BODY, RICHTEXT_DEMO_SPANS, DEMO_STABLE_IDS[5]
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body, format, stable_id) VALUES (6, NULL, :key, 'Second root note', :body, 'todotxt', :stable_id)",
    second, TODOTXT_DEMO_BODY, DEMO_STABLE_IDS[6]

  # The two `ref` links into `Getting started` (id 2) come out of the
  # bodies above now, not out of literal INSERTs (D7, ticket #1). That
  # reversal is the point: this fixture used to hand-write rows because
  # nothing in burl could produce them, and a hand-written row is now
  # *wrong* rather than merely artificial -- `Notes#sync_links!` derives
  # this table from body text, so a row with no `[[...]]` behind it
  # would be deleted the first time its note was flushed, and a session
  # that edited `A nested note` would silently lose a backlink the
  # fixture claimed.
  #
  # Synced through the real API for every seeded note, not just the two
  # that link, so the fixture is exactly what the app would have written
  # -- including the notes that correctly produce nothing.
  #
  # Still no new *notes*: every `expect/*.rules` file asserts a row count
  # and most assert row indices (see this file's own header), and the
  # backlink pair is deliberately the same two notes it always was, so
  # every backlinks expectation stands unchanged.
  notes = Burl::Notes.new(sql)
  notes.all.each { |note| notes.sync_links!(note.id, note.body) }

  # And the blocks behind each body (ADR-0016 part 3, ticket #40), for
  # exactly the reason the paragraph above gives about `links`: the rows
  # up there are hand-written, and since #40 a hand-written note row is
  # *incomplete* rather than merely artificial. `notes.body` is
  # materialised from `blocks`, so a note with no blocks has a body
  # nothing stands behind -- it is outside the content hash, and the first
  # block written to it would materialise an empty one over the text.
  #
  # Through the real API, and after `sync_links!` rather than before, so
  # the ids `#bind_link_ids!` may have written into these bodies are the
  # text that gets blocked.
  notes.all.each { |note| notes.blocks.replace_all(note.id, note.body) }

  # What that gives the CONTEXT column: BACKLINKS something real to list
  # on `Getting started` (two of them, from `A nested note` and
  # `Second root note`), LINKS OUT something real on those two, and
  # `Welcome`/`Examples`/the rest -- which link to nothing and are
  # linked from nothing -- as the equally necessary fixture for both
  # empty cases.
  #
  # One known cosmetic gap the todo.txt half of that fixture shows:
  # `Second root note`'s link is drawn uncoloured in the *structural*
  # todo.txt view, because that renderer colours whole space-separated
  # tokens (priority, +project, @context) and a two-word `[[...]]` is
  # not one. It is a real link everywhere it matters -- listed, drawn
  # blue in the editor, followable with Ctrl+Enter -- and colouring it
  # there means teaching that renderer about spans that cross its
  # tokens, which is its own change. Ticket #17 (a click on a link
  # follows it) inherits exactly that boundary and widens it by
  # nothing: a click follows what is drawn as a link, so this one is
  # clickable in the source view and not in the todo.txt structural
  # view -- the same known gap in a second place rather than a new one.

  # Two attachments on `Second root note` (id 6), one of each visible
  # shape -- see this file's own note above. Everything else in the tree
  # is deliberately left with none, which is what makes the empty
  # ATTACHMENTS section (five of the six notes) the equally necessary
  # half of the fixture, exactly as `Welcome`/`Examples` are for
  # backlinks.
  #
  # `#add`, not `#add_file`: there is no file on disk to attach here,
  # and `#add_file`'s only job over this is choosing embed-vs-link by
  # the settings threshold, which a fixture that wants one of each has
  # already chosen for itself.

  # #525's guidance, and **both acceptance states**, because a corpus
  # that only ever shows the default photographs the state that needs
  # no feature.
  #
  # Written through `Guidance#set` rather than by INSERT, deliberately:
  # `set` calls `Merkle#touch!`, so the guidance object exists and
  # `accept!` can compute the real content hash. A raw INSERT here
  # would leave rows with no object -- which is a real state, is what
  # `seed/guidance-unreadable.sql` exercises on purpose, and is not
  # what these two rows are for.
  #
  # **`accept!` writes under `DeviceId.current`**, which the render
  # harness pins to `burl-demo-fixture` (`harness.sh:403`). That is
  # what makes the accepted frame reproducible on any machine instead
  # of green only for whoever recorded it.
  guidance = Burl::Guidance.new(sql)
  # Note 2 carries more than the box can show, on purpose: the section
  # is capped at a third of the pane, so this is what makes
  # `guidance-scrolled` a frame of a SCROLLED box rather than a frame
  # of a box that happens to fit. A fixture whose content never exceeds
  # the cap would let every scroll assertion pass against a build where
  # scrolling does nothing.
  guidance.set(2_i64, [
    "Keep examples runnable.",
    "Prefer the shortest one that still fails.",
    "Name the population an enumeration is over, not just its members.",
    "A green suite is not evidence that an assertion's premise still holds.",
  ])
  # The `[[Examples]]` is a PIN, not decoration: guidance renders it
  # as literal text and follows nothing. A link here would make a rule
  # depend on a note that may itself be unaccepted, which is the hole
  # inversion arriving through a reference.
  guidance.set(5_i64, ["Never widen a public type to make a spec pass.",
                       "See [[Examples]] before adding one."])
  # Note 2 accepted, note 5 left unaccepted -- one of each, side by
  # side in the same tree, which is what makes the two marks
  # distinguishable in one frame rather than across two runs.
  # This is the one accept a program makes with no person there. It is
  # the notebook this call just made, with the fixed text above, so no
  # one else's words are accepted. Without a host key that can be read
  # or made, the notebook opens with note 2 unaccepted too.
  begin
    guidance.accept!(2_i64)
  rescue Burl::AcceptSignature::NoKey
  end
  attachments = Burl::Attachments.new(sql)
  attachments.add(6_i64, ATTACHMENT_DEMO_FILENAME, ATTACHMENT_DEMO_BODY.to_slice, "text/markdown")
  attachments.add_shortcut(6_i64, ATTACHMENT_DEMO_SHORTCUT)

  db.save
end
