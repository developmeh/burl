/**
 * @name Shell-out built by interpolation
 * @description A backtick command, a `system` call or a `Process.run`,
 *              `Process.new` or `Process.exec` whose command or argument
 *              list has an expression pasted into a string. Syntax only:
 *              an expression inside `Process.quote(...)` is passed over,
 *              and a command built on an earlier line is not seen.
 * @kind table
 * @id crystal/security/shell-interpolation
 */

import Crystal
import SecuritySyntax
import SecuritySinks

from Ast::Call c, string how, string part, string shell, Ast::AstNode e, Location l
where
  shellOut(c, how) and
  e = pastedAt(builtString(c, part), _) and
  not isQuoted(e) and
  (if throughShell(c) then shell = "shell" else shell = "no shell") and
  l = c.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, scopeName(c) as scope, how,
  part, shell, describe(e) as pasted
order by file, line, pasted
