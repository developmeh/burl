## Q5a, Q5d, Q5e: a filled Other draws its answer on the field's underline, and typing opens the box just after the label. Approve? {single}

Cost: none. Buys: Other reads like Q2's answered short answer. Fails: nothing known.

- [x] 2026-10-05 2026-10-05 Approve as drawn (recommended)
- [ ] Other: ___

## Q5b: you answered Other: Juniper, then chose Yes. What happens to the typed text? {single}

Keep: the source becomes `- [ ] Other: Juniper`. Cost: a stale answer you did not pick stays in the note. Buys: switching back is one click, and nothing you typed is lost. Fails: someone reading the raw markdown could take it for an answer; `burl_question_answers` does not. Reset: cost, a click erases what you typed. Buys: the note holds only the live answer. Fails: switching back means retyping.

- [x] 2026-10-05 2026-10-05 Keep it, muted (recommended)
- [ ] Reset to ___
- [ ] Other: ___

## Q5c: is a malformed question a todo? It draws with a muted "- invalid" tag (two ticks under pick one, a marker with no list, or a ticked empty field) {single}

Open task: cost, a broken question sits in your open count until it is fixed. Buys: it cannot hide as done, and one click on an option repairs a two-tick pick-one. Fails: a marker with no list stays open until the source is edited. Not a task: cost, it is invisible in TASKS. Fails: an agent's malformed ask goes unnoticed.

- [ ] One open task, as drawn (recommended)
- [ ] Not a task at all
- [x] 2026-10-05 2026-10-05 Other: Mark it as complete but label it as invalid to the ui and the MCP

**Ruled 2026-10-05 (Paul, through question prompts), the short-answer editor grows.** Paul: *"I would like a multi line edit for short answer or better yet just force me into the edit mode if I exceed the line input size"*, then *"I tend to write quite a lot"*. Ruled:
- **The field wraps and grows downward as he types, and he stays in nav mode.** This follows the annotation editor's rule from 2026-09-25 (plan 185): word-wrapped at the field's inner width, starting at one row, the height re-derived every frame from the wrapped rows, **capped at the body pane's visible height**, after which it scrolls inside itself. Enter saves and Esc cancels, as in Q3.
- **An answer is one markdown line** (`- [x] <answer>` / `- [x] Other: <answer>`). There are no real newlines: the field wraps, the source line does not break. Indented continuation lines are not part of an answer (they would collide with the nested-task ruling).
- The fixed 300x22 box in Q3 and Q5e is superseded. New frames (Q3b, the field wrapped over several rows, and Q3c, at its cap and scrolling) come to Paul before this is built. The rest of slice 3 does not wait for them.

## Questions for Paul: frames Q3b and Q3c, the growing short-answer field (asked 2026-10-05, coordinator)

The frames are attached to this note. Q3b shows the field wrapped over four rows. It is as wide as the body pane, and the next question moves down. Q3c shows the field at its cap, the body pane's height. It scrolls inside itself with a thumb on the right edge, and the caret stays visible.

## Q3b and Q3c: approve the growing field as drawn? {single}

Cost: none, since wrapping already exists in raylib-widgets (burl-44, read off source) and the new code is UI layout. Buys: long answers in place, without leaving nav mode. Fails: nothing known.

- [x] 2026-10-05 2026-10-05 Approve as drawn (recommended)
- [ ] Other: ___

## A long answer and Esc: what does Esc do to what you have typed? {single}

Esc discards: Q3's rule today. Cost: one stray Esc throws away paragraphs. Buys: Esc always means "never mind". Esc saves a draft: the text is kept in memory, unsaved, and comes back the next time you open that field this session. Cost: a draft you cannot see until you reopen the field. Buys: nothing is lost by accident. Fails: the draft is gone when burl closes. Esc saves the answer: Esc behaves like Enter. Cost: there is then no way to cancel except clearing the text.

- [x] 2026-10-05 2026-10-05 Esc keeps a draft for this session (recommended)
- [ ] Esc discards, as in Q3
- [ ] Esc saves, like Enter
- [ ] Other: ___
