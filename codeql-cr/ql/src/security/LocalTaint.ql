/**
 * @name A value from outside reaches a shell, a statement or a path
 * @description A value from ARGV, ENV, STDIN, an HTTP request or a
 *              database row that reaches a command that is run, the text
 *              of an SQL statement, or a part of a path after the first.
 *              Followed through assignments, pasted strings and calls,
 *              and between the methods of one class or module by name.
 *              Not followed through an instance variable or into a
 *              method of another object, and passed over once it is
 *              turned into a number, quoted for the shell, cut to its
 *              file name or tested. The last three columns are the line
 *              the value comes in at, how many assignments it passes
 *              through, and the locals those give it to.
 * @kind table
 * @id crystal/security/local-taint
 */

import Crystal
import SecuritySyntax
import LocalFlow

from
  Ast::AstNode source, string what, Ast::AstNode sink, string kind, Ast::Call c, string how,
  Location l, string via
where
  isSource(source, what) and
  isSink(sink, kind, c, how) and
  flowsTo(source, sink, kind) and
  l = c.getLocation() and
  (
    via = localsBetween(source, sink, kind) and via != ""
    or
    localsBetween(source, sink, kind) = "" and via = "(no local)"
  )
select l.getFile().getRelativePath() as file, l.getStartLine() as line, scopeName(c) as scope, kind,
  how, what, source.getLocation().getStartLine() as source_line,
  assignmentsBetween(source, sink, kind) as assignments, via
order by file, line, kind, source_line
