/**
 * @name Work done before the caller is admitted
 * @description In a method whose name starts with a `handlerPrefix`
 *              (SecurityNames.qll: `handle_` by default), a body read
 *              (`body`, `body_io`, `gets_to_end`), a call on `File`, `Dir`
 *              or `FileUtils`, or a crystal-db call on a receiver, written
 *              before the method's first call named by `admissionCall`
 *              (by default `authenticate`, `authorize` and their `!` and
 *              `?` forms). Syntax only: "before" is the order the lines
 *              are written in, not the order they run in, and a method
 *              that never makes such a call is not looked at, so
 *              admission done by the method's caller is outside it. The
 *              last column is the line of the first admission.
 * @kind table
 * @id crystal/security/work-before-admission
 */

import Crystal
import SecuritySyntax
import SecuritySinks
import SecurityNames

/** Holds if `d` is a method named like a request handler: see `handlerPrefix`. */
predicate isHandler(Ast::Def d) { exists(string p | handlerPrefix(p) and d.getName().prefix(p.length()) = p) }

/** Holds if `c` admits or turns away the caller. */
predicate isAdmission(Ast::Call c) { admissionCall(c.getName()) }

/** Gets the line and column of `n` as one number, for ordering within a file. */
int position(Ast::AstNode n) {
  result = n.getLocation().getStartLine() * 100000 + n.getLocation().getStartColumn()
}

/** Gets the first call in the handler `d` that admits or turns away the caller. */
Ast::Call firstAdmission(Ast::Def d) {
  isHandler(d) and
  result = min(Ast::Call c | isAdmission(c) and enclosingDef(c) = d | c order by position(c))
}

/** Holds if `c` does work an unadmitted caller should not cause: `what` names it. */
predicate isWork(Ast::Call c, string what) {
  c.getName() = ["body", "body?", "body_io", "body_io?", "gets_to_end"] and what = "body read"
  or
  pathName(c.getObj()) = ["File", "Dir", "FileUtils"] and what = "file system"
  or
  exists(c.getObj()) and isDbMethod(c.getName()) and what = "database"
}

from Ast::Def d, Ast::Call work, string what, Ast::Call admission, Location l
where
  admission = firstAdmission(d) and
  isWork(work, what) and
  enclosingDef(work) = d and
  position(work) < position(admission) and
  l = work.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, d.getName() as scope, what,
  describe(work) as call, admission.getLocation().getStartLine() as admitted_at
order by file, line, call
