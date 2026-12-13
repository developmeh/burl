/**
 * @name A value from outside reaches a shell, a statement or a path
 * @description A value from ARGV, ENV, STDIN, an HTTP request or a database
 *              row that reaches a command, SQL text or a path. Followed
 *              within one class or module; see the table query of the same
 *              name for the full reading.
 * @kind problem
 * @problem.severity error
 * @security-severity 9.1
 * @precision low
 * @id crystal/security/local-taint-alert
 * @tags security
 *       external/cwe/cwe-078
 *       external/cwe/cwe-089
 *       external/cwe/cwe-022
 */

import Crystal
import SecuritySyntax
import LocalFlow

from Ast::AstNode source, string what, Ast::AstNode sink, string kind, Ast::Call c, string how
where
  isSource(source, what) and
  isSink(sink, kind, c, how) and
  flowsTo(source, sink, kind)
select c, "A value from " + what + " reaches " + kind + " (" + how + ")."
