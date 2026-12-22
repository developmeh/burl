/**
 * The steps of LocalFlow without the ones that take what a call gives back
 * to hold its receiver and its arguments. For a value that has to arrive
 * as itself: a response fetched with a TLS context is not the context.
 */

import Crystal
import LocalFlow

/** Holds if `src` is what the call `to` is made on, or an argument of it. */
private predicate givenToCall(Ast::AstNode src, Ast::Call to) {
  src = [to.getObj(), to.getArgs(_), to.getNamedArgs(_).getValue()]
}

/** Holds if the value of `src` reaches `to` in one step, as itself or as a part of a string or a list. */
predicate narrowStep(Ast::AstNode src, Ast::AstNode to) {
  localStep(src, to) and not givenToCall(src, to)
}
