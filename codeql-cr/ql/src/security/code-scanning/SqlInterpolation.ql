/**
 * @name SQL built by interpolation
 * @description A string with an expression pasted into it, passed to a call
 *              that runs SQL. Syntax only; see the table query of the same
 *              name for the full reading.
 * @kind problem
 * @problem.severity warning
 * @security-severity 8.8
 * @precision low
 * @id crystal/security/sql-interpolation-alert
 * @tags security
 *       external/cwe/cwe-089
 */

import Crystal
import SecuritySyntax
import SecuritySinks

from Ast::Call c, Ast::StringInterpolation sql, string why, Ast::AstNode e
where
  sqlStatement(c, sql, why) and
  e = pastedAt(sql, _)
select c, "SQL built by interpolation (" + why + "): " + describe(e) + " is pasted into a string run as SQL."
