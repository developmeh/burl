/**
 * @name A value from an HTTP request picks the host of an outgoing request
 * @description A value from an HTTP request (its query, form, body, headers,
 *              cookies or path) that reaches the URL or the host of a call
 *              on `HTTP::Client` or `HTTP::WebSocket`, with nothing on the
 *              way that fixes the host. Followed within one class or module.
 * @kind problem
 * @problem.severity error
 * @security-severity 9.1
 * @precision low
 * @id crystal/security/request-forgery-alert
 * @tags security
 *       external/cwe/cwe-918
 */

import Crystal
import SecuritySyntax
import LocalFlow

/** Gets the argument of `c` at `index`, or the one it names `name`. */
bindingset[index, name]
Ast::AstNode argumentOf(Ast::Call c, int index, string name) {
  result = c.getArgs(index)
  or
  exists(Ast::NamedArgument a |
    a = c.getNamedArgs(_) and a.getName() = name and result = a.getValue()
  )
}

/**
 * Holds if `n` names where `c` connects to. The verbs of a client that is
 * already made (`client.get(path)`) are not here: its host is fixed.
 */
predicate isUrlSink(Ast::AstNode n, Ast::Call c, string how) {
  how = pathName(c.getObj()) + "." + c.getName() and
  (
    pathName(c.getObj()) = ["HTTP::Client", "HTTP::WebSocket"] and
    c.getName() = "new" and
    n = [argumentOf(c, 0, "host"), argumentOf(c, 0, "uri")]
    or
    pathName(c.getObj()) = "HTTP::Client" and
    (
      c.getName() = ["get", "post", "put", "patch", "delete", "head", "options"] and
      n = argumentOf(c, 0, "url")
      or
      c.getName() = "exec" and n = argumentOf(c, 1, "url")
    )
  )
}

from Ast::AstNode source, string what, Ast::AstNode sink, Ast::Call c, string how
where
  isSource(source, what) and
  what = "HTTP request" and
  isUrlSink(sink, c, how) and
  flowsTo(source, sink, "url")
select c, "A value from " + what + " picks the host of " + how + "." + macroBranchNote(c)
