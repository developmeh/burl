/**
 * @name Shell command built by interpolation
 * @description A shell-out whose command string has an expression pasted
 *              into it without Process.quote. Syntax only.
 * @kind table
 * @id crystal/demo/shell-out-interpolation
 */

import Crystal

from Call c, string pasted
where
  (
    c.getName() = "system" and c.getReceiver() = ""
    or
    c.getName() = "`" // a backtick command
    or
    c.getName() = "run" and c.getReceiver() = "Process"
  ) and
  pasted = c.getArg(0).getInterpolation().getAnUnquotedExpression()
select c.getLocation().getFile().getRelativePath() as file, c.getLocation().getStartLine() as line,
  c.getScope() as scope, pasted
order by file, line
