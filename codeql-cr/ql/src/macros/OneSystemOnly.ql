/**
 * @name Expansions some runs did not make
 * @description Every expansion that one run of a program made and another run of the same
 *              program did not, with the program and the system of each run that made it:
 *              code for one system only, or under a flag one run set. Read from the
 *              expansion pass, so it has rows only when a program was run two or more
 *              times.
 * @kind table
 * @id crystal/macros/one-system-only
 */

import Macros

from MacroExpansion e, Location l, ExpansionRun run
where
  e.isInSomeRunsOnly() and
  run = e.getARun() and
  l = e.getSite() and
  exists(ExpansionRun other |
    other.getEntry() = run.getEntry() and not crystal_macro_expansion_in_run(e, other)
  )
select l.getFile().getRelativePath() as file, l.getStartLine() as line,
  l.getStartColumn() as column, e.toString() as expansion, run.getEntry() as program,
  run.getTarget() as target, run.getFlags() as flags, e.getFirstLine() as firstLine order by
    file, line, column, program, target, flags
