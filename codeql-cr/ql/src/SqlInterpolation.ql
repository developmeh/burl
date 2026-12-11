/**
 * @name SQL built by interpolation
 * @description A DB.query or DB.exec whose SQL string has an expression
 *              pasted into it. Syntax only: types are not known.
 * @kind table
 * @id crystal/demo/sql-interpolation
 */

import Crystal

from Call c, string pasted
where
  c.getReceiver() = "DB" and
  c.getName() = ["query", "exec"] and
  pasted = c.getArg(0).getInterpolation().getAnExpression()
select c.getLocation().getFile().getRelativePath() as file, c.getLocation().getStartLine() as line,
  c.getScope() as scope, pasted
order by file, line
