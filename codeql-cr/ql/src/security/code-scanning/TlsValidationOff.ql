/**
 * @name TLS certificate validation turned off
 * @description A client's TLS context that accepts any certificate:
 *              `Context::Client.insecure`, `verify_mode = NONE`, or
 *              `from_hash` with `"verify_mode" => "none"`. Reported at the
 *              line that turns validation off. Syntax only.
 * @kind problem
 * @problem.severity warning
 * @security-severity 7.5
 * @precision low
 * @id crystal/security/tls-validation-off-alert
 * @tags security
 *       external/cwe/cwe-295
 */

import Crystal
import SecuritySyntax
import LocalFlow
import NarrowSteps

/** Holds if `t` is written as a client's TLS context, or a union with one. */
predicate namesClientContext(Ast::AstNode t) {
  pathName(t) = "OpenSSL::SSL::Context::Client"
  or
  namesClientContext(t.(Ast::Union).getTypes(_))
}

/** Holds if `c` makes a client's TLS context; `how` names the way. */
predicate makesContext(Ast::Call c, string how) {
  c.getName() = ["new", "insecure", "from_hash"] and
  namesClientContext(c.getObj()) and
  how = c.getName()
}

/** Holds if the context `src` holds is what `to` holds: `tap` gives back what it was called on. */
predicate contextStep(Ast::AstNode src, Ast::AstNode to) {
  narrowStep(src, to)
  or
  to.(Ast::Call).getName() = "tap" and src = to.(Ast::Call).getObj()
}

/** Holds if the instance variable `v` is written, in its class, with the type of a client's context. */
predicate isTypedField(Ast::InstanceVar v) {
  exists(Ast::TypeDeclaration t |
    namesClientContext(t.getDeclaredType()) and
    typeAround(t) = typeAround(v) and
    v.getName() = [t.getVar().(Ast::InstanceVar).getName(), "@" + t.getVar().(Ast::Var).getName()]
  )
}

/** Holds if `n` is a client's TLS context, not a server's: one made here, or one whose written type says so. */
predicate isClientContext(Ast::AstNode n) {
  makesContext(n, _)
  or
  namesClientContext(n.(Ast::Arg).getRestriction())
  or
  isTypedField(n)
  or
  exists(Ast::Assign a |
    a.getTarget().(Ast::InstanceVar).getName() = n.(Ast::InstanceVar).getName() and
    typeAround(a) = typeAround(n) and
    isClientContext(a.getValue())
  )
  or
  exists(Ast::AstNode mid | isClientContext(mid) and contextStep(mid, n))
}

/** Holds if `n` is written as the mode that accepts any certificate. */
predicate isNoneMode(Ast::AstNode n) {
  pathName(n).regexpMatch("(.*::)?VerifyMode::NONE") or
  n.(Ast::SymbolLiteral).getValue().toLowerCase() = "none"
}

/** Holds if a later statement beside `set` gives the same local another mode. */
predicate isSetAgain(Ast::Call set) {
  exists(Ast::Expressions e, int i, int j, Ast::Call later |
    e.getExpressions(i) = set and
    e.getExpressions(j) = later and
    i < j and
    later.getName() = "verify_mode=" and
    later.getObj().(Ast::Var).getName() = set.getObj().(Ast::Var).getName() and
    not isNoneMode(later.getArgs(0))
  )
}

/** Holds if `v` is read only to set the context up: `ctx.verify_mode = ...`, `ctx.add_options(...)`. */
predicate isSetUp(Ast::Var v) {
  exists(Ast::Call c |
    c.getObj() = v and
    (c.getName().matches("%=") or c.getName() = ["add_options", "remove_options", "add_modes"])
  )
}

/** Holds if `a` keeps a value in a local that nothing reads but its own setup. */
predicate isNeverUsed(Ast::Assign a) {
  exists(string name | name = a.getTarget().(Ast::Var).getName() |
    not exists(Ast::Var read |
      read.getName() = name and
      localScope(read, name) = localScope(a, name) and
      startsBefore(a, read) and
      not read = any(Ast::Assign other).getTarget() and
      not isSetUp(read)
    )
  )
}

/** Holds if `made`, the call that makes a context, is only ever kept in a local nothing uses. */
predicate isIdle(Ast::AstNode made) {
  exists(Ast::Assign a |
    isNeverUsed(a) and
    (a.getValue() = made or a.getValue().(Ast::Call).getName() = "tap" and a.getValue().(Ast::Call).getObj() = made)
  )
}

/** Holds if the context `made` makes is the one `n` holds. */
predicate madeAs(Ast::Call made, Ast::AstNode n) {
  makesContext(made, _) and n = made
  or
  exists(Ast::AstNode mid | madeAs(made, mid) and contextStep(mid, n))
}

/** Holds if `c` turns validation off; `how` says with what. */
predicate turnsOff(Ast::Call c, string how) {
  makesContext(c, "insecure") and how = "Context::Client.insecure" and not isIdle(c)
  or
  makesContext(c, "from_hash") and
  how = "from_hash, verify_mode none" and
  not isIdle(c) and
  exists(Ast::HashLiteral h, Ast::AstNode given, int i |
    given = c.getArgs(0) and
    (given = h or narrowStep(h, given)) and
    h.getEntriesKey(i).(Ast::StringLiteral).getValue() = "verify_mode" and
    h.getEntriesValue(i).(Ast::StringLiteral).getValue().toLowerCase() = "none"
  )
  or
  c.getName() = "verify_mode=" and
  how = "verify_mode = NONE" and
  isNoneMode(c.getArgs(0)) and
  isClientContext(c.getObj()) and
  not isSetAgain(c) and
  not exists(Ast::Call made | madeAs(made, c.getObj()) and isIdle(made))
}

from Ast::Call c, string how
where turnsOff(c, how)
select c, "TLS certificate validation is turned off (" + how + ")." + macroBranchNote(c)
