# Remarks and questions

[Guide](README.md)

Four things for people who share a notebook with an assistant or a second copy: remarks on a line, questions with answer choices, a view of what changed, and marks for lines two writers changed at once. Terms such as gutter and footer chip are explained in [the parts of the window](notebooks-and-tree.md#the-parts-of-the-window).

## Leave a remark on a line

A remark is a comment attached to one line of a markdown note. While editing, move the pointer over a line: a faint "+" appears in the gutter. To add one:

1. Click the "+", then **+ add remark**.
2. Type the remark.
3. Click **add** (Ctrl/Cmd+Enter), or **cancel** (Esc).

A line with remarks shows an amber mark and a count; click it to open the remark cards, oldest first. Each card has a **remove** control, with an undo while the card stays open. Remarks are stored in the notebook, so they travel with every copy.

The ANNOTATIONS section of the context column lists the remarks in the open note; click a row to scroll to its line. The footer shows "N remarked lines".

A remark card shows when it was written, not who wrote it.

## Answer a question

A question is a markdown heading ending in `{single}` (pick one) or `{multi}` (pick any) above a checkbox list. In the reading view, click one option for `{single}` or any number for `{multi}`. A list item written `___` (or `Other: ___`) becomes a short-answer field: click it, type, press Enter. Answers are saved in the note as ordinary checkbox lines. An unanswered question counts as one open task.

An assistant can ask a question for you to answer; see [AI assistants](ai-assistants.md).

## See what changed since you last looked

This starts off, and is turned on per notebook: open Settings, find the "This file" section and press **turn on** beside "What changed: off". From then on, when a note has changed since this device last showed it, a `changes` chip appears in the footer. Click it: new lines are tinted green, removed lines are red and struck through. Editing the note closes that view. To stop marking changes, press **turn off** on the same row.

## When another writer changes a line you have open

If an assistant, a second burl window or a peer changes a line while you have it open, your text stays and a mark appears in the gutter beside the line; the footer shows "N marked lines". Hover the mark to see both versions and click it to choose **Keep mine** or **Take theirs**. The mark waits until you answer, even across restarts. Steps are in [Resolve a write conflict](../how-to/resolve-a-write-conflict.md).

Importing a copy queues a different kind of conflict; see [Export, copies and sync](export-and-sync.md).

## Questions this page answers

- How do I comment on a single line?
- How do I write a multiple-choice question in a note?
- How do I see what changed since I last looked?
- What is the mark in the gutter beside a line?
- What do "marked lines" and "remarked lines" in the footer mean?
