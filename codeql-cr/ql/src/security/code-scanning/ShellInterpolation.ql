/**
 * @name Shell-out built by interpolation
 * @description A command run through the shell or a program with an
 *              expression pasted into it. Syntax only; see the table query
 *              of the same name for the full reading.
 * @kind problem
 * @problem.severity error
 * @security-severity 9.8
 * @precision low
 * @id crystal/security/shell-interpolation-alert
 * @tags security
 *       external/cwe/cwe-078
 */

import Crystal
import SecuritySyntax
import SecuritySinks

from Ast::Call c, string how, string part, Ast::AstNode e
where
  shellOut(c, how) and
  e = pastedAt(builtString(c, part), _) and
  not isQuoted(e)
select c,
  "Shell-out built by interpolation (" + how + "): " + describe(e) + " is pasted in." + macroBranchNote(c)
