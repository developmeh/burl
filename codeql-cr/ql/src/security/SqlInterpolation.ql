/**
 * @name SQL built by interpolation
 * @description A string with an expression pasted into it, passed to a
 *              call that runs SQL. Syntax only, so "runs SQL" is one of two
 *              guesses: the call has the name of a crystal-db method
 *              (`exec`, `query_all`, ...) and a receiver, or the string
 *              starts with an SQL keyword in capitals. A pasted number
 *              literal is passed over. A statement built on an earlier
 *              line is not seen.
 * @kind table
 * @id crystal/security/sql-interpolation
 */

import Crystal
import SecuritySyntax

/** Holds if `name` is a method of crystal-db that takes the statement first. */
predicate isDbMethod(string name) {
  name =
    [
      "exec", "query", "query_one", "query_one?", "query_all", "query_each", "scalar", "prepare",
      "build", "fetch_or_build_prepared_statement"
    ]
}

/** Gets the text `s` starts with, when it starts with text. */
string firstText(Ast::StringInterpolation s) {
  result = s.getExpressions(0).(Ast::StringLiteral).getValue()
}

/** Holds if `s` starts with an SQL keyword in capitals, after any white space. */
predicate startsLikeSql(Ast::StringInterpolation s) {
  firstText(s)
      .regexpMatch("(?s)\\s*(SELECT|INSERT|UPDATE|DELETE|REPLACE|CREATE|DROP|ALTER|PRAGMA|WITH|ATTACH|DETACH|VACUUM|ANALYZE|REINDEX|SAVEPOINT|RELEASE|ROLLBACK|BEGIN|EXPLAIN)\\b.*")
}

/** Gets a string handed to `c`, as a positional or a named argument. */
Ast::StringInterpolation stringArgument(Ast::Call c) {
  result = c.getArgs(_) or result = c.getNamedArgs(_).getValue()
}

from Ast::Call c, Ast::StringInterpolation sql, string why, Ast::AstNode e, Location l
where
  (
    sql = c.getArgs(0) and
    exists(c.getObj()) and
    isDbMethod(c.getName()) and
    (if startsLikeSql(sql) then why = "db method, SQL text" else why = "db method")
    or
    sql = stringArgument(c) and
    startsLikeSql(sql) and
    not (sql = c.getArgs(0) and exists(c.getObj()) and isDbMethod(c.getName())) and
    why = "SQL text"
  ) and
  e = pastedAt(sql, _) and
  l = c.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, scopeName(c) as scope,
  c.getName() as call, why, describe(e) as pasted
order by file, line, pasted
