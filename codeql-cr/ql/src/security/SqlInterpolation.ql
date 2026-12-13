/**
 * @name SQL built by interpolation
 * @description A string with an expression pasted into it, passed to a
 *              call that runs SQL. Syntax only, so "runs SQL" is one of two
 *              guesses: the call has the name of a crystal-db method
 *              (`exec`, `query_all`, ...) and a receiver, or the string
 *              starts with an SQL keyword in capitals. A pasted number
 *              literal is passed over, and so is a name passed through a
 *              call `sqlIdentifierQuote` names (SecurityNames.qll:
 *              `quote_identifier` by default). A statement built on an
 *              earlier line is not seen.
 * @kind table
 * @id crystal/security/sql-interpolation
 */

import Crystal
import SecuritySyntax
import SecuritySinks

from Ast::Call c, Ast::StringInterpolation sql, string why, Ast::AstNode e, Location l
where
  sqlStatement(c, sql, why) and
  e = pastedAt(sql, _) and
  not isQuotedSqlName(e) and
  l = c.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, scopeName(c) as scope,
  c.getName() as call, why, describe(e) as pasted
order by file, line, pasted
