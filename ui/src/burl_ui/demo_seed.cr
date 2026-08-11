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

def seed_demo(db : Burl::Database)
  sql = db.db
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (1, NULL, 1.0, 'Welcome', 'Start here.')"
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (2, 1, 1.0, 'Getting started', 'D2 tree spike.')"
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (3, 1, 2.0, 'Examples', '')"
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body, format) VALUES (4, 3, 1.0, 'A nested note', :body, 'markdown')",
    MARKDOWN_DEMO_BODY
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (5, 3, 2.0, 'Another one', '')"
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body, format) VALUES (6, NULL, 2.0, 'Second root note', :body, 'todotxt')",
    TODOTXT_DEMO_BODY
  db.save
end
