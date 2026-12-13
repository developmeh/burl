/**
 * @name Methods a macro wrote
 * @description Every method that is nowhere in the code as written, because a macro
 *              generated it: its name, where the written code is that it came out of, and
 *              the macro that wrote it. `getter name` writes one, and so does a `def`
 *              inside `{% if flag?(:darwin) %}`. Read from the expansion pass, so it has
 *              rows only for a database that expansions were loaded into, and only for
 *              code the compiler reached in those runs.
 * @kind table
 * @id crystal/macros/expanded-defs
 */

import Macros

from ExpandedDef d, MacroExpansion e, Location l
where e = d.getExpansion() and l = e.getSite()
select l.getFile().getRelativePath() as file, l.getStartLine() as line,
  l.getStartColumn() as column, d.getName() as name, e.toString() as writtenBy,
  d.getTextStartLine() as lineInExpansion order by file, line, column, lineInExpansion, name
