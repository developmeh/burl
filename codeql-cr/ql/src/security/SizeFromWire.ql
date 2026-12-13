/**
 * @name A size read from a request or a parsed answer, used with no bound
 * @description A number made by `to_i`, `to_i64`, `to_u64` (and their
 *              other widths and `?` forms) from a request header, query
 *              or form parameter, or by `as_i` or `as_i64` from a parsed
 *              JSON field, that reaches a size: `Bytes.new`, `Slice.new`
 *              or `Array.new`'s first argument, the length in `x[start,
 *              length]`, or `IO.copy`'s limit. Followed as LocalFlow.qll
 *              follows a value. Passed over when the method compares a
 *              local it passes through with a constant, a number or an
 *              instance variable (`<`, `<=`, `>`, `>=`, `min`, `clamp`),
 *              or passes it through `min` or `clamp` given one. Syntax
 *              only: the comparison may come after the use or bound
 *              nothing, a bound in a helper is not seen, and a source is
 *              known by the names of the calls it is read with.
 * @kind table
 * @id crystal/security/size-from-wire
 */

import Crystal
import SecuritySyntax
import LocalFlow

/** Holds if `n` is a call that reads from a request or a form: `headers`, `query_params`, `params`, `form_params`. */
predicate isWireRead(Ast::AstNode n) {
  n.(Ast::Call).getName() = ["headers", "query_params", "params", "form_params"]
}

/** Holds if `n` is written inside `top`, or is `top`. */
predicate within(Ast::AstNode n, Ast::AstNode top) { n = top or n.getParent+() = top }

/** Holds if `name` is a conversion to an integer: `to_i`, `to_u64?` and the like. */
bindingset[name]
predicate isToInt(string name) { name.regexpMatch("to_[iu](8|16|32|64)?\\??") }

/**
 * Holds if `c` makes a number from the wire: `what` says how. Either the
 * conversion itself, or a `try` whose block is one: `x.try(&.to_i64?)`.
 */
predicate isWireNumber(Ast::Call c, string what) {
  isToInt(c.getName()) and
  exists(Ast::AstNode r | within(r, c.getObj()) and isWireRead(r) |
    what = describe(c)
  )
  or
  c.getName() = ["as_i", "as_i64", "as_i?", "as_i64?"] and what = describe(c)
  or
  c.getName() = "try" and
  isToInt(c.getBlock().getBody().(Ast::Call).getName()) and
  exists(Ast::AstNode r | within(r, c.getObj()) and isWireRead(r)) and
  what = describe(c.getObj()) + ".try(&." + c.getBlock().getBody().(Ast::Call).getName() + ")"
}

/** Holds if `n` is where a number is used as a size: `how` names it. */
predicate isSize(Ast::AstNode n, string how) {
  exists(Ast::Call c |
    exists(string t | t = ["Bytes", "Slice", "Array"] |
      pathName(c.getObj()).regexpMatch("(.*::)?" + t) and
      c.getName() = "new" and
      n = c.getArgs(0) and
      how = t + ".new"
    )
    or
    c.getName() = ["[]", "[]?"] and n = c.getArgs(1) and how = "[start, length]"
    or
    isCallOn(c, "IO", "copy") and n = c.getArgs(2) and how = "IO.copy limit"
  )
}

/** Holds if the method `d` compares the local `name` with a constant, a number or an instance variable. */
predicate boundsVariable(Ast::Def d, string name) {
  exists(Ast::Call cmp, Ast::AstNode other |
    enclosingDef(cmp) = d and
    cmp.getName() = ["<", "<=", ">", ">=", "min", "clamp"] and
    (
      cmp.getObj().(Ast::Var).getName() = name and other = cmp.getArgs(_)
      or
      cmp.getArgs(_).(Ast::Var).getName() = name and other = cmp.getObj()
    ) and
    (
      other instanceof Ast::Path or
      other instanceof Ast::NumberLiteral or
      other instanceof Ast::InstanceVar
    )
  )
}

/** Holds if `n` is `min` or `clamp` given a constant, a number or an instance variable: `x.clamp(0, MAX)`, `Math.min(x, MAX)`. */
predicate isBoundingCall(Ast::AstNode n) {
  exists(Ast::Call c | c = n |
    c.getName() = ["min", "clamp"] and
    (
      c.getArgs(_) instanceof Ast::Path or
      c.getArgs(_) instanceof Ast::NumberLiteral or
      c.getArgs(_) instanceof Ast::InstanceVar
    )
  )
}

/** Holds if the wire number `src` reaches `n` with no bound on the way. */
predicate unboundedTo(Ast::Call src, Ast::AstNode n) {
  isWireNumber(src, _) and n = src
  or
  exists(Ast::AstNode mid |
    unboundedTo(src, mid) and
    localStep(mid, n) and
    not boundsVariable(enclosingDef(n), n.(Ast::Var).getName()) and
    not isBoundingCall(n)
  )
}

from Ast::Call src, string what, Ast::AstNode sink, string how, Location l
where
  isWireNumber(src, what) and
  isSize(sink, how) and
  unboundedTo(src, sink) and
  l = sink.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, scopeName(sink) as scope,
  how, what as number, src.getLocation().getStartLine() as read_at
order by file, line, read_at
