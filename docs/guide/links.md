# Links, embeds and citations

[Guide](README.md)

How to link one note to another, quote a line from another note, and see what links to what. For anyone writing in the desktop app; the [context column](notebooks-and-tree.md#the-parts-of-the-window) shows the results.

## Link to a note

Type `[[`. A picker drops down listing notes ranked by your text; Up and Down move, Enter accepts and Escape dismisses. When no note has exactly that title, the picker also offers to create one. The result is a wiki link such as `[[Storage engine]]`; `[[Storage engine|the notes]]` shows "the notes" instead. Links work inside code too.

Pick from the picker and burl writes a stable form, `[[Storage engine::<id>]]`, where `<id>` is the note's own identifier, so the link keeps pointing at the note after it is renamed. See [stable ids](notebooks-and-tree.md#stable-ids-and-history).

Click a link, or put the caret in it and press Ctrl/Cmd+Enter, to follow it. Alt+Left goes back. Links to web addresses open in your browser.

## Who links where

The context column shows **BACKLINKS** (notes that link here) and **LINKS OUT** (where this note links). A link whose target does not exist shows "(note missing)".

## Embed a line from another note

A line that holds only an embed, `![[Title::<line id>|label]]`, draws that line of another note as a card in the reading view. Click the card's title to jump to the source. To write one, right-click a note > **Copy reference** > **as embed**, or press Ctrl/Cmd+Shift+C with the reading caret on a line, then paste.

**Copy reference** also has **as info** (a text block describing the note) and **as link** (a `burl://` link you can paste anywhere).

## Cite a line

Put an embed inside a sentence and it becomes a numbered superscript. The cited lines list under **SOURCES** and in the **CITATIONS** section of the context column. Exports turn them into footnotes; see [export and sync](export-and-sync.md).

## Questions this page answers

- How do I link one note to another?
- What happens to a link when I rename the note?
- How do I see which notes link to this one?
- How do I show another note's line inside this one?
- How do I copy a link to a note?
- How do I footnote a source?
