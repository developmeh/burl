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

  - first item
  - second item
    - a nested one

  ```crystal
  puts "hello"
  ```
  MD

# `Second root note` (id 6) -- the todo.txt fixture. One task of each
# shape `Todotxt::TodoLine` can carry: a prioritised one, a completed one
# (with the completion date the parser strips), and plain ones with
# +project and @context tags in mid-sentence position rather than tidily
# at the end, which is where they actually turn up.
TODOTXT_DEMO_BODY = <<-TXT
  (A) Call Mom @phone +family
  x 2026-08-01 Buy milk @errands
  Write the +burl design addendum @desk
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

RICHTEXT_DEMO_SPANS = <<-JSON
  [{"from":0,"to":4,"bold":true},
   {"from":6,"to":12,"italic":true},
   {"from":18,"to":26,"color":[230,41,55]},
   {"from":38,"to":44,"color":[0,121,241]}]
  JSON

def seed_demo(db : Burl::Database)
  sql = db.db
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (1, NULL, 1.0, 'Welcome', 'Start here.')"
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (2, 1, 1.0, 'Getting started', 'D2 tree spike.')"
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (3, 1, 2.0, 'Examples', '')"
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body, format) VALUES (4, 3, 1.0, 'A nested note', :body, 'markdown')",
    MARKDOWN_DEMO_BODY
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body, format, rich_spans) VALUES (5, 3, 2.0, 'Another one', :body, 'richtext', :spans)",
    RICHTEXT_DEMO_BODY, RICHTEXT_DEMO_SPANS
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body, format) VALUES (6, NULL, 2.0, 'Second root note', :body, 'todotxt')",
    TODOTXT_DEMO_BODY

  # Two `ref` links into `Getting started` (id 2), which is what gives the
  # CONTEXT column's BACKLINKS section something real to list -- and what
  # makes `Welcome`/`Examples`/the rest, which nothing links to, the
  # equally necessary fixture for the empty case.
  #
  # Written as literal rows rather than through any user-facing flow for
  # the same reason `RICHTEXT_DEMO_SPANS` above is: there *is* no
  # user-facing flow. Nothing in burl writes a `ref` link today -- the
  # `links` table is read-only in practice (`Notes#backlinks`,
  # `#tagged_with`, `#symlink_children` all read it, nothing inserts),
  # and extracting `[[wikilinks]]` out of a body into it is its own
  # planned item. So the fixture is the schema's own shape, inserted
  # directly, exactly as a body-scanning link pass would eventually leave
  # it.
  #
  # No new *notes*: every `expect/*.rules` file asserts a row count and
  # most assert row indices (see this file's own header), and these rows
  # deliberately keep that untouched -- a link is not an outline row.
  sql.exec "INSERT INTO links (src_id, dst_id, kind) VALUES (4, 2, 'ref')"
  sql.exec "INSERT INTO links (src_id, dst_id, kind) VALUES (6, 2, 'ref')"
  db.save
end
