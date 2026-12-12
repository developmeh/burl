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

/** Holds if `c` starts a program, and `how` names the way it is written. */
predicate shellOut(Ast::Call c, string how) {
  not exists(c.getObj()) and c.getName() = "`" and how = "backticks"
  or
  not exists(c.getObj()) and c.getName() = "system" and how = "system"
  or
  exists(string name | name = ["run", "new", "exec"] |
    isCallOn(c, "Process", name) and how = "Process." + name
  )
}

/** Holds if `c` hands its command to a shell, as far as the call itself says. */
predicate throughShell(Ast::Call c) {
  c.getName() = ["`", "system"]
  or
  exists(Ast::NamedArgument shell | shell = c.getNamedArgs(_) and shell.getName() = "shell" |
    not exists(Ast::BoolLiteral no | no = shell.getValue() and not no.isValue())
  )
}

/** Gets the string that is `c`'s command (`part` is "command") or one of its arguments ("argument"). */
Ast::StringInterpolation builtString(Ast::Call c, string part) {
  part = "command" and
  (
    result = c.getArgs(0)
    or
    exists(Ast::NamedArgument a | a = c.getNamedArgs(_) and a.getName() = "command" |
      result = a.getValue()
    )
  )
  or
  part = "argument" and
  exists(Ast::AstNode list |
    list = c.getArgs(1)
    or
    exists(Ast::NamedArgument a | a = c.getNamedArgs(_) and a.getName() = "args" |
      list = a.getValue()
    )
  |
    result = list or
    result = list.(Ast::ArrayLiteral).getElements(_) or
    result = list.(Ast::TupleLiteral).getElements(_)
  )
}

/** Holds if `e` is `Process.quote(...)` or one of its two variants. */
predicate isQuoted(Ast::AstNode e) {
  isCallOn(e, "Process", ["quote", "quote_posix", "quote_windows"])
}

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
