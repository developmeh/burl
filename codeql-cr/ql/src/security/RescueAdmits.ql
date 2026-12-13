/**
 * @name A check that answers yes when it fails
 * @description In a method whose name ends in `?`, or whose return type is
 *              written with a `checkReturnType` in it (SecurityNames.qll:
 *              `Decision` by default), a `rescue` arm whose value is `true`
 *              or a constant named by `yesConstant` (`Allowed` or `Granted`
 *              by default), or that holds a `return true`. An error inside
 *              the check then admits. The last column names what the arm
 *              rescues. Syntax only: the arm's value is its last
 *              statement as written, and a rescue in a method of another
 *              name, whose answer a check then returns, is not seen.
 * @kind table
 * @id crystal/security/rescue-admits
 */

import Crystal
import SecuritySyntax
import SecurityNames

/** Holds if `d` is a method that answers a check. */
predicate isCheck(Ast::Def d) {
  d.getName().matches("%?")
  or
  exists(string t | checkReturnType(t) | pathName(d.getReturnType()).matches("%" + t + "%"))
}

/** Gets the value of `body`: its last statement, or itself when it is one. */
Ast::AstNode valueOf(Ast::AstNode body) {
  result = body.(Ast::Expressions).getExpressions(max(int i | exists(body.(Ast::Expressions).getExpressions(i))))
  or
  not body instanceof Ast::Expressions and result = body
}

/** Holds if `n` answers yes: `true`, or a constant whose last name is a `yesConstant`. */
predicate isYes(Ast::AstNode n) {
  n.(Ast::BoolLiteral).isValue()
  or
  exists(Ast::Path p | p = n | yesConstant(p.getNames(max(int i | exists(p.getNames(i))))))
}

/** Gets how the literal or constant `n` is written. */
string yesText(Ast::AstNode n) {
  exists(Ast::BoolLiteral b | b = n | if b.isValue() then result = "true" else result = "false")
  or
  result = pathName(n)
}

/** Holds if the rescue arm `r` answers yes: `how` says how. */
predicate admits(Ast::Rescue r, string how) {
  isYes(valueOf(r.getBody())) and how = "its value is " + yesText(valueOf(r.getBody()))
  or
  exists(Ast::Return ret |
    ret.getParent+() = r and isYes(ret.getExp()) and how = "return " + yesText(ret.getExp())
  )
}

/** Gets what `r` rescues, as written, or `everything` for a bare `rescue`. */
string rescued(Ast::Rescue r) {
  if exists(r.getTypes(_))
  then result = concat(int i | exists(r.getTypes(i)) | describe(r.getTypes(i)), ", " order by i)
  else result = "everything"
}

from Ast::Def d, Ast::Rescue r, string how, Location l
where
  isCheck(d) and
  enclosingDef(r) = d and
  admits(r, how) and
  l = r.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, d.getName() as scope, how,
  rescued(r) as rescues
order by file, line
