/**
 * @name A value from the command line, the environment, standard input or a database row reaches a shell, a statement or a path
 * @description A value from ARGV, ENV, STDIN or a database row that reaches
 *              a command, SQL text or a path. These sources are given by
 *              whoever starts the program or owns its notebook; an HTTP
 *              request is RemoteTaint's. Followed within one class or
 *              module; see the table query LocalTaint for the full reading.
 * @kind problem
 * @problem.severity warning
 * @security-severity 5.0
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
  what != "HTTP request" and
  isSink(sink, kind, c, how) and
  flowsTo(source, sink, kind)
select c, "A value from " + what + " reaches " + kind + " (" + how + ")." + macroBranchNote(c)
