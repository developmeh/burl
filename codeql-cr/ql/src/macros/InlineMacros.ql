/**
 * @name Macro language outside a macro
 * @description Every `{% if %}`, `{% for %}`, `{{ }}` and `{% verbatim %}` written outside
 *              a `macro`, outermost only, in file and line order. The compiler expands each
 *              where it stands, so the code around it is not all the code there is. Read
 *              from the parser's tree alone, so it holds for every database.
 * @kind table
 * @id crystal/macros/inline
 */

import Macros

from InlineMacro m, Location l
where l = m.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line,
  l.getStartColumn() as column, m.getNodeClass() as nodeClass order by file, line, column
