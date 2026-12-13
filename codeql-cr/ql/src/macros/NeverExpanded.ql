/**
 * @name Macro language no run expanded
 * @description Every piece of macro language outside a macro that the compiler did not
 *              expand in any loaded run, in file and line order: it is in a method nothing
 *              calls, in a file the program does not require, or the code is as written
 *              and what it would expand to is not in the database. No rows unless
 *              expansions were loaded. Reads both sides: the places from the parser, and
 *              that nothing was expanded there from the expansion pass.
 * @kind table
 * @id crystal/macros/never-expanded
 */

import Macros

from InlineMacro m, Location l
where
  exists(ExpansionRun run) and
  l = m.getLocation() and
  not exists(MacroExpansion e | e.getWrittenNode() = m)
select l.getFile().getRelativePath() as file, l.getStartLine() as line,
  l.getStartColumn() as column, m.getNodeClass() as nodeClass order by file, line, column
