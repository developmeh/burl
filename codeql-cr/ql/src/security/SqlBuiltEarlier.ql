/**
 * @name SQL built before the call that runs it
 * @description A string with a value pasted into it that starts with an
 *              SQL keyword in capitals, built in one statement and handed
 *              as the statement argument of a crystal-db call (`exec`,
 *              `query_all`, ...) in another: the case `SqlInterpolation`
 *              cannot see, because it reads only the call. Followed as
 *              LocalFlow.qll follows a value: through assignments, `+=`,
 *              `<<` and calls inside one method, and into methods of the
 *              same class by name. A pasted literal is passed over, and so
 *              is a name passed through a call `sqlIdentifierQuote` names
 *              (SecurityNames.qll); what else the pasted value holds is
 *              not looked at.
 * @kind table
 * @id crystal/security/sql-built-earlier
 */

import Crystal
import SecuritySyntax
import SecuritySinks
import LocalFlow

/** Holds if `s` reads as a statement with a value pasted into it that is not a quoted name. */
predicate builtSql(Ast::StringInterpolation s) {
  startsLikeSql(s) and exists(Ast::AstNode e | e = pastedAt(s, _) and not isQuotedSqlName(e))
}

/** Holds if the statement `s` reaches `n`. */
predicate reachesFrom(Ast::StringInterpolation s, Ast::AstNode n) {
  builtSql(s) and n = s
  or
  exists(Ast::AstNode mid | reachesFrom(s, mid) and localStep(mid, n))
}

from Ast::StringInterpolation s, Ast::Call c, Ast::AstNode arg, Ast::AstNode e, Location l
where
  arg = c.getArgs(0) and
  exists(c.getObj()) and
  isDbMethod(c.getName()) and
  reachesFrom(s, arg) and
  arg != s and
  e = pastedAt(s, _) and
  not isQuotedSqlName(e) and
  l = c.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, scopeName(c) as scope,
  c.getName() as call, s.getLocation().getStartLine() as built_at, describe(e) as pasted
order by file, line, built_at, pasted
