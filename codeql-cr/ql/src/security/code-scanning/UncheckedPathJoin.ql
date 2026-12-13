/**
 * @name File path joined from a value with no check
 * @description A path built from a value that the method never tests.
 *              Syntax only; see the table query of the same name for the
 *              full reading.
 * @kind problem
 * @problem.severity warning
 * @security-severity 7.5
 * @precision low
 * @id crystal/security/unchecked-path-join-alert
 * @tags security
 *       external/cwe/cwe-022
 */

import Crystal
import SecuritySyntax
import SecuritySinks

from Ast::Call c, string how, Ast::AstNode v
where
  v = valueIn(joinedPart(c, how)) and
  not isPassedOver(v) and
  not testsVariable(enclosingDef(c), v.(Ast::Var).getName())
select c, "Path joined from an unchecked value (" + how + "): " + describe(v) + "."
