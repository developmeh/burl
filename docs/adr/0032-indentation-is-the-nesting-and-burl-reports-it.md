# 0032. Indentation is the nesting, and burl reports it rather than enforcing it

## Status

Accepted — 2026-09-02.

Filed as #291 and settled with the reader that implements it; #300 is
the MCP surface built on top of the same afternoon, which is why the two
landed in that order. Inherits 0016's standing rule ("a fact stored
twice is a fact that can disagree with itself") and follows 0031 in
being burl policy on top of a format that says nothing at all here.

## Context

Both of burl's task grammars already carry nesting, and until #291
neither meant anything by it.

**Markdown has it structurally.** `MarkdownTasks.scan` walks cmark's
document tree and finds tasklist items at any depth — `- [ ] a`,
`  - [ ] b`, `    - [ ] c` all come back — and returns them **flat**, in
document order, with no depth field on `Item`. The tree knew the answer
and the scan threw it away.

**todo.txt has it as whitespace.** `Layout#indent` captures a line's
leading whitespace verbatim and `#to_line` writes it back, which is why
an indented task round-trips byte for byte; #255 gave the reading view a
pixel indent so an indented task also *looks* nested. So the fact was in
the file, on the screen, and read by nothing.

A person who indents one task under another means the second is part of
the first. That is not a guess about intent — it is the only reason to
press Tab on a task line, and burl had been faithfully preserving the
gesture while declining to understand it.

## Decision

**A task is a child of the nearest task enclosing it, and that relation
is derived on every scan from the text itself.**

Four parts. The last two are the ones that took an ADR.

### 1. Nothing is written to say so

No `parent:` pair, no `id:` scheme, no column in any table. The
indentation *is* the encoding, and a second one would be two things that
can disagree — the shape of every reintegration bug in this repo (#283's
`is_copy` is the scar). `Tasks::Task` gains `depth`, `parent_line`,
`children` and `open_children`, all computed by `TaskNesting` per scan
and stored nowhere, exactly as `Task#line` is recomputed per scan and
`TaskList.tags` is derived rather than kept.

This is also what keeps the todo.txt side honest. **Indentation is not
in the format.** burl is reading meaning into whitespace the spec says
nothing about, and that is the right kind of extension precisely because
it is invisible to everyone else: another tool round-trips the file,
preserves the whitespace because it preserves whitespace, and ignores
the hierarchy. Nothing breaks and nobody has to agree. A `parent:` pair
would instead be noise every other tool carries around and cannot use.

### 2. Each grammar is asked with its own authority

The rule is one sentence in both grammars. *Who answers it* is not, and
pretending otherwise would create the disagreement this ADR exists to
prevent.

* **Markdown asks cmark.** An item's parent is the nearest tasklist item
  it is nested inside, read straight off the tree. Markdown's own rule
  for what is nested is the marker's content column, not "more spaces":

      - [ ] one
       - [ ] two

  is two **siblings** in CommonMark, and cmark is what draws this file in
  burl's reading view. A whitespace measurement would answer 1 > 0,
  call the second a child, and put burl's structure at odds with burl's
  own rendering of the same bytes.

* **todo.txt asks the whitespace**, because there is nothing else to
  ask. A task's parent is the nearest task above it with a strictly
  smaller indent column; equal columns are siblings; a blank line
  between them changes nothing, since a blank line is a paragraph break
  in somebody's file and says nothing about structure.

A tab advances to the next multiple of four. todo.txt has no rule to
inherit, CommonMark's is the one already in this tree, and four is what
the editor's own Tab inserts (`Settings::DEFAULT_TAB_SIZE`) — so the
three agree by construction rather than by coincidence. A file mixing
tabs and spaces gets a defined answer rather than a good one, and burl
does not warn: a warning about somebody's whitespace is noise on every
other line of their file.

The relation is between **tasks**. A checkbox nested inside a plain
bullet has no task enclosing it and is a root, which is what "the
nearest task enclosing it" says when there is none.

### 3. The nesting is a fact about the note, not about the listing

`Tasks.of_body` scans whole, then nests, then filters — in that order,
and the order is load-bearing. A `+project` filter that ran first would
drop a parent, promote its children to roots and report a structure the
file does not have. So `parent_line` can name a task a filter removed,
and `open_children` can count one.

### 4. burl reports it and never refuses

This was #291's open question: is an implied dependency something burl
*enforces* — refusing to complete a parent with open children — or
something it shows?

**It shows.** burl's own precedent runs that way (`Conflicts.resolve!`
binds to no key; the merge dialog refuses to choose, because a decision
that discards somebody's work stays with the person at the screen), but
ticking a parent early discards nothing, so the precedent alone does not
settle it.

What settles it is where the relation comes from. **Nobody declared this
dependency.** burl inferred it from leading whitespace, and an app that
refuses on an inference is an app arguing with a person about a fact
they never asserted. The remedy would be re-indenting a line in order to
get permission to tick a box — a worse gesture than the one being
prevented, and one that damages the file to satisfy the tool.

So `Tasks::Task#blocked?` is a name for `open_children > 0`, the wire
carries the counts, and every tool that can tick a box ticks whatever it
is pointed at.

## Consequences

**The MCP surface can read the structure it could already write.** #300
puts `depth`, `parent_line`, `children` and `open_children` on every
`burl_task_list` row and gives `burl_task_create` a `parent_line` that
places a child under its parent. That costs about sixty-three bytes a
row, which moved #298's measured listing bound from 31,000 to 34,000 —
the bound doing its job rather than being wrong.

**One rule, one implementation.** `burl_task_create`'s insert finds the
end of a parent's subtree by reading `Task#depth`, not by measuring
indents a second time, so a listing's answer and an insert's answer
cannot come apart. #291 landing before #300 is what made that possible;
building the reader after the writer is how two encodings that can
disagree get created.

**The panel does not draw it yet.** Nothing in the UI changed: the
reading view has drawn the pixel indent since #255, and roll-up counts
or a blocked marker on a task row are a design question this ADR does
not answer. The reader is there when somebody wants to.

**A file with accidental indentation now says something it did not
mean.** A stray leading space on a todo.txt line makes that task a child
of the line above it. It always looked that way in the reading view;
now the listing agrees. The cost is a wrong `depth`, never a refused
gesture or a rewritten line — which is part 4 earning its place.

**Deleting a parent does not delete its children.** They keep their
indentation and re-attach to the nearest less-indented task still above
them. `burl_task_delete` says so; nothing in burl deletes a subtree,
because a subtree is not a thing the file stores.
