/**
 * @name Macro code that was not read
 * @description Every `{% if %}`, `{% for %}` and `{% verbatim %}` block and every `macro`
 *              definition, with its first and last line. The code inside is text to the
 *              extractor, so no other query has looked at it: a clean answer from them
 *              covers the rest of the file only. The extractor's last line gives the same
 *              counts for the whole run.
 * @kind table
 * @id crystal/macros/unread-macro-code
 */

import Crystal

from UnreadMacroCode m, Location l, string what
where
  l = m.getLocation() and
  (if m.isBlock() then what = "block" else what = "definition")
select l.getFile().getRelativePath() as file, l.getStartLine() as line, l.getEndLine() as lastLine,
  m.getLines() as lines, what order by file, line
