# app.cr: rename, paste and clipboard -- the reasoning

Moved out of `ui/src/burl_ui/app.cr` on 2026-09-26 by the comment pass
of plan note 251 (*PLAN -- shrink app.cr*), under the rule accepted
there: a comment block of 15 lines or more is read paragraph by
paragraph, and history and rationale move here while contract stays at
the code. Each section below is the moved text **verbatim**, under an
anchor the code points at with a `# Why:` line, so the reasoning is read
at the same sha as the code it explains.

<a id="begin-rename-a-method"></a>
## `App#begin_rename!`: why a method rather than the `"rename"` action's body

A method rather than the body of the `"rename"` action since
ticket #24, because creating a note now ends here too: a brand
new row is called "New note", which is never what anyone meant,
so the create actions open the field instead of leaving the
user to go and ask for it. Both callers want the identical
three lines, and the `"rename"` entry reaching for this is what
keeps `build_actions` a table of input verbs rather than
something that dispatches into itself by string.

<a id="clipboard-single-line"></a>
## `App#clipboard_single_line`: why the first line, and why no newline at all

`RaylibWidgets::Clipboard.read` normalizes `\r\n`/`\r` to `\n`
(see its own comment) but deliberately does not strip them --
`TextEditor` wants the line breaks, being a multi-line editor.
Neither of this method's two callers can hold one: a note title
is a single row in the outline and a find query is a single
line in a box, and a `\n` sitting inside either would be an
invisible character shifting every column measurement after it,
which is the exact hazard `Clipboard`'s normalization exists to
avoid one step earlier.

*Correction (Open 364, not part of the moved text): "two callers" was
already stale when this paragraph was moved. Count the callers with
`git grep clipboard_single_line` rather than trusting a figure written
down; the comment at the code now asserts none.*

**First line, not "joined with spaces" and not "newlines
stripped".** Clipboard text with a trailing newline is the
overwhelmingly common multi-line case here -- a line yanked out
of a terminal, a file, or a list -- and first-line is exactly
right for it while both joining rules would leave a trailing
space or silently glue on whatever came next. For a genuinely
multi-paragraph clipboard the result is visibly the first line,
which the user can see and fix, rather than a 400-character
run-on that reads as neither a title nor a query and would be
truncated by the length cap anyway. The one case this loses on
is a clipboard whose *first* line is empty ("\nfoo"), where the
paste does nothing; that is rare, and it is the same nothing an
empty clipboard does rather than a new failure mode.
