# Remarks and questions

[Guide](README.md)

Four things for people who share a notebook with an assistant or a second copy: remarks on a line, questions with answer choices, a view of what changed, and marks for lines two writers changed at once. Terms such as gutter and footer chip are explained in [the parts of the window](notebooks-and-tree.md#the-parts-of-the-window).

## Leave a remark on a line

A remark is a comment attached to one line of a markdown note. While editing, move the pointer over a line: a faint "+" appears in the gutter. To add one:

1. Click the "+", then **+ add remark**.
2. Type the remark.
3. Click **add** (Ctrl/Cmd+Enter), or **cancel** (Esc).

A line with remarks shows an amber mark and a count; click it to open the remark cards, oldest first. Each card has a **remove** control, with an undo while the card stays open. Remarks are stored in the notebook, so they travel with every copy.

In the reading view, a line with remarks has a blue triangle in the gutter. Click it to open the same cards, with reply, remove and undo, and click it again to close them; the note stays in the reading view while you reply.

When an assistant or another copy of the notebook removes a remark whose card you have open, the remark keeps a row reading "removed elsewhere - undo" until the card closes. Undo puts the remark back, and your other copies get it back when they next merge. With the card closed, the footer says "1 remark removed elsewhere".

The ANNOTATIONS section of the context column lists the remarks in the open note; click a row to scroll to its line. The footer shows "N remarked lines".

A remark card shows when it was written. A remark an assistant wrote also shows the assistant's name; your own show the time only.

## Answer a question

A question is a markdown heading ending in `{single}` (pick one) or `{multi}` (pick any) above a checkbox list. In the reading view, click one option for `{single}` or any number for `{multi}`. A list item written `___` (or `Other: ___`) becomes a short-answer field: click it, type, press Enter. Answers are saved in the note as ordinary checkbox lines. An unanswered question counts as one open task.

An assistant can ask a question for you to answer; see [AI assistants](ai-assistants.md).

## Close a question nobody will answer

A question that no longer needs an answer can be closed as stale. Point at the line of its heading that ends in the gray words saying what kind of question it is, such as "pick one": a **mark stale** link appears after them. Click it. The question is then drawn in gray, those words end in "stale", and its choices do nothing. It no longer counts as an open question on the bell in the footer, and the note's task count lists it as done. To answer it after all, point at that line again and click **reopen**.

In the note's text the heading ends in `{single stale}` or `{multi stale}`, so typing or deleting the word does the same. A stale question that also has a ticked choice counts as answered; that can happen when a copy where someone answered it is merged in.

Archiving a note closes its unanswered questions as stale. Undo the archive with Ctrl/Cmd+Z and they are open again, unless a heading was changed in the meantime, which stays as it is. A note moved back out of the Archive keeps its questions stale; reopen each one you still need. To list stale questions, search for `?stale`; see [Search](search.md).

## See what changed since you last looked

When an assistant edits your notes, or you merge in a copy someone else worked on, burl can show which notes changed and which of their lines are new, changed or gone since you last looked at them. The setting is called **What changed**.

![The note Release checklist open in the changes view: an added line tinted green, a changed line's old version struck through in red above its new version in green, a removed line red and struck through, and the footer reading "showing 3 changes since you looked". In the tree, Release checklist and Second root note have bold titles, because both changed since they were last looked at.](img/changes-view.png)

The What changed setting starts off, and is turned on per notebook: open Settings (Ctrl/Cmd+,), find the **This file** section and press **turn on** beside "What changed: off". Turning it on counts every note as seen at that moment, so only later changes are shown. **turn off** on the same row turns it off again.

While What changed is on:

- A note with lines that changed since you last looked has its title in **bold** in the tree.
- In the reading view, a `changes` chip appears in the footer. Click it to open the changes view, shown above.
- In the changes view, new lines are tinted green and removed lines are red and struck through. A changed line shows its old version in red, struck through, above the new one in green. The view is read-only; clicking `src` or starting to edit closes it.
- In the changes view, rest the pointer on a changed line for a second and a card says who wrote it: you (with this computer's name), another computer, an assistant, or the copy a merged line came from. A line with no recorded author says "No author recorded". With [identity](settings-and-command-line.md#sign-your-saves) on, your own name is green when your signature on the line checks out.
- In the editor, the gutter beside an added or changed line is tinted green, and a small red wedge in the gutter points at the place where lines were removed.
- The footer counts the changes:
  - while reading: "3 changes since you looked";
  - while the changes view is open: "showing 3 changes since you looked";
  - in the editor: "2 changed - 1 removed since you looked".

A note counts as looked at when you leave it after it has been open for about two seconds. Its highlighting stays while you read it and clears when you move to another note. Arrowing down the tree past a note does not count, so its title stays bold. A note created since you last looked counts as changed, with every line new, until you look at it.

The green tint, the red wedge and the changes view are drawn for markdown notes and for todo.txt notes in their list view (see [Tasks](tasks.md)). Notes in the plain, richtext and code formats (see [Writing in a note](writing.md)), and todo.txt's matrix and calendar views, show only the bold title and the footer count.

The What changed setting is saved in the notebook, so a copy of the whole file carries it. When two copies merge, a change made in only one of them is kept, and if both changed it the later change wins. What you last looked at is kept per device, so each computer keeps its own record for the notebook. The first time a computer opens the notebook with What changed on, it counts every note as seen at that moment, and marks only the changes after it.

## The bell in the footer

At the left of the footer's chips, a bell shows two numbers, such as "2 | 1": the notes that changed since you last looked, then the questions waiting for an answer anywhere in the notebook. Clicking it opens a short list with tabs:

- **Changes**: the five notes that changed most recently, newest first. Each shows when it changed and how many lines were added, changed and removed, and a note holding an unanswered question is marked "? 1 open". Click the bell or its first number to open this tab.
- **Remarks**: the lines with remarks that are new since you looked, each with its note and line, who wrote the newest remark and when, and its first words. Click a row to open the note with that line's remark card open.
- **Questions**: the notes holding unanswered questions, newest asked first, each with its newest question. Click the bell's second number to open this tab.
- **To accept**: what waits for your accept on this computer: notes whose guidance you have not accepted here, recipes with a schedule or a trigger that you have not accepted here, and dated todo lines that wait for you. Click a row to open its note and accept there; the list itself accepts nothing. **Read and accept (N)...** under the hint opens [the To accept page](#the-to-accept-page), which lists every guidance text and recipe that waits and has one button for them all. **Not now** at a row's right end puts that row off on this computer until its text changes, and **Show them** at the foot lists the rows you put off. A row you put off is still not accepted. The tab lists what you have not accepted on this computer yourself: guidance that a computer or person you trust signed can already be in force while its note is listed. The bell's numbers do not count this tab; open the bell and press **To accept**.

Switch between the tabs at the top of the list. Click a note to open it. Esc, a click outside, or a second click on the same number closes the list.

The bell is grey at "0 | 0". In a notebook with What changed off, it shows one number, the open questions, and opens on Questions. Its Changes tab then holds a **Turn it on** link that opens Settings.

## The Updates view

**Open Updates** at the foot of the bell's list fills the main pane with every note that changed since you last looked, with the same line counts. With What changed on, opening it from the Questions tab lists open questions instead.

- **day**, **week** and **all** list every note changed in the last 24 hours, the last 7 days, or ever, including notes you have already read. Each says "changed", or "new note" if it was created in that time. burl remembers your choice for each notebook on this computer.
- **? open questions** lists every note holding an unanswered question, however old.

Each row names who wrote its changes, in the words of the hover card above ("you" with this computer's name, another computer, an assistant). A note two writers changed names both, the newest first, and the names are cut short before the counts are. A line with no recorded author is "No author recorded", and so is a line that was only removed. Under **day**, **week** and **all**, a row names the writer of its note's newest line.

The **sort** control at the right end of the header row switches the list between **time** and **who**. Under **who** there is a heading for each writer, the writer with the newest change first, and a row under a heading counts only that writer's lines; a note whose only news is remarks goes under the author of its newest remark. **← Updates** keeps the sort you chose, but burl does not save it: the list opens sorted by time again.

Click a row to open the note, with its changes shown, or at its question. **← Updates** at the top right, or Esc, brings you back to the list as you left it. Esc in the list closes it.

To turn an open question into a task, right-click its row in the **? open questions** list and choose **Convert to task...** (every other row's menu offers only **Open**). The picker lists your todo.txt notes, starts on the one you converted into last time in this notebook, and takes a few letters to find another; **+ New todo note...** makes a todo.txt note called "Todo" beside the question's note and uses it. Enter adds one line to that note: today's date, "Answer:", the question and a link back to it. The list stays where it was, and a strip names the note with **Open it**.

In a notebook with What changed off, the view says so and offers **Turn it on**. The questions filter still works.

## The To accept page

**Read and accept (N)...** fills the main pane with every guidance text and every recipe with a schedule or a trigger that waits for your accept on this computer. It is a row of the menu while a text waits, with `Assistants and recipes wait` under it where the window has room for the whole menu, and a line under the hint in the bell's **To accept** tab. Opening it accepts nothing, and nothing opens it by itself. The menu counts what waits when the notebook opens and each time the menu opens, so its number can be a moment behind: a row with nothing left opens a page that says nothing waits.

Each row shows how long the text is and who wrote it as far as burl knows. `not signed` means no key signed the text. `signed as "NAME", not somebody you trust` means a key signed it and that key does not count on this computer; the name is the one the key's holder chose. `written by you, on "NAME"` and `written by "NAME"` are for a key that counts here: this computer's, a computer linked with it, a person you trust, or an assistant you ticked. A name always stands in quotes, and `you` never does. A recipe is always `not signed`. A yellow band counts the texts whose writer burl does not know. If the notebook came from somebody else, read each one before you accept.

Click a row to read its text in place, and click it again to close it. A recipe's row also shows every verb note it uses, in full, and says when the recipe reads the whole notebook. A line that holds a character burl cannot draw, such as a zero-width space or a letter outside its font, shows `?` for that character and ends with `(this line has characters burl cannot draw)`. **Not now** in an opened row puts the row off until its text changes, as in the bell, and **Show it** at the foot brings the rows you put off back. In a narrow window every sentence and every name wraps to the lines it needs, and the button stays at the bottom of the pane while the rest scrolls above it. Where the yellow band scrolls too, the button is dim, says `read the yellow note to accept`, and accepts nothing until the whole band has been on screen; a press on it then goes to the band.

**Accept these N** accepts every text on the page as it reads there, on this computer, all together. A text that changes while the page is open is marked `changed while this list was open` and left out of the button until you open its row again. A text that starts to wait while the page is open is not added. Guidance that was removed, and dated todo lines, are counted at the foot and accepted on their own notes. No key presses the button: Enter, Delete and Tab do nothing while the page is shown. If this computer's key cannot sign, or the notebook cannot be written, nothing is accepted, the list stays, and the page says why. Esc, a click in the tree, or selecting another note closes the page.

## When another writer changes a line you have open

burl combines two changes to one line when they touch different words. If one writer changes `(A)` to `(B)` and another adds `+tag` to the same task, the line gets both. When both changed the same word, burl asks you instead of mixing their letters: `2 eggs` made `12 eggs` by one and `6 eggs` by the other is a conflict, not `16 eggs`. A word is whatever stands between spaces, so a number, a date and a word with its comma each count as one, and text written without spaces, such as Japanese, counts as one long word. The same rule applies when you [merge a copy](export-and-sync.md#bring-changes-back).

If an assistant, a second burl window or a peer changes a line while you have it open, your text stays and a mark appears in the gutter beside the line, in the editor and the reading view. A notice at the top of the note says how many lines in it have write conflicts, with arrows to step between them, and the blue "N conflicts" chip beside the footer's bell counts them across the notebook. Click the mark to unfold a card with every version in full, and choose **Keep mine** or **Take this**. The mark waits until you answer, even across restarts. Steps are in [Resolve a write conflict](../how-to/resolve-a-write-conflict.md).

Importing a copy queues a different kind of conflict; see [Export, copies and sync](export-and-sync.md).

## Questions this page answers

- How do I comment on a single line?
- How do I write a multiple-choice question in a note?
- How do I close a question nobody will answer, or open it again?
- How do I see what changed since I last looked?
- Why is a note's title bold in the tree?
- What do the green tint and the red wedge in the gutter mean?
- How do I see what an assistant changed in my notes?
- What do the numbers on the bell in the footer mean?
- How do I accept everything that waits on this computer in one go?
- How do I see everything that changed this week?
- How do I get back to the list of updates after opening a note?
- How do I find questions that are still waiting for an answer?
- What is the mark in the gutter beside a line?
- What do the "N conflicts" chip and "remarked lines" in the footer mean?
