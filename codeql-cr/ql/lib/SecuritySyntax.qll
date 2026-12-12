/**
 * What the three security queries of ql/src/security share (plan 2459,
 * slice 4). Everything here reads the syntax tree and nothing else: a call
 * is matched by its name and by how its receiver is written, and nothing
 * knows what type a value has or which def a call reaches.
 */

import Crystal

/** Holds if `n` is a literal that is not a string: a value the source fixes. */
predicate isFixedValue(Ast::AstNode n) {
  n instanceof Ast::NumberLiteral or
  n instanceof Ast::CharLiteral or
  n instanceof Ast::BoolLiteral or
  n instanceof Ast::NilLiteral or
  n instanceof Ast::SymbolLiteral
}

/**
 * Gets an expression pasted into the string `s` with `#{...}`, at place
 * `index` among the string's pieces. The literal pieces between them are
 * not results, and neither is a pasted number or other fixed value.
 */
Ast::AstNode pastedAt(Ast::StringInterpolation s, int index) {
  result = s.getExpressions(index) and
  not result instanceof Ast::StringLiteral and
  not isFixedValue(result)
}

/** Gets the name of the constant or type `p`, as written: `A::B`. */
string pathName(Ast::Path p) { result = concat(int i | | p.getNames(i), "::" order by i) }

/** Holds if `c` is written `<receiver>.<name>`, with the constant `receiver` in front. */
predicate isCallOn(Ast::Call c, string receiver, string name) {
  pathName(c.getObj()) = receiver and c.getName() = name
}

/**
 * Gets a short text for `n`, to show in a result row: the name where the
 * node has one, and otherwise the node's class between angle brackets.
 */
string describe(Ast::AstNode n) {
  result = n.(Ast::Var).getName()
  or
  result = n.(Ast::InstanceVar).getName()
  or
  result = n.(Ast::ClassVar).getName()
  or
  result = n.(Ast::Global).getName()
  or
  result = pathName(n)
  or
  result = "\"" + n.(Ast::StringLiteral).getValue() + "\""
  or
  result = n.(Ast::NumberLiteral).getValue()
  or
  n instanceof Ast::StringInterpolation and result = "\"...#{...}...\""
  or
  exists(Ast::Call c, string args | c = n |
    (if exists(c.getArgs(_)) or exists(c.getNamedArgs(_)) then args = "(...)" else args = "") and
    (
      result = describe(c.getObj()) + "." + c.getName() + args
      or
      not exists(c.getObj()) and result = c.getName() + args
    )
  )
  or
  not n instanceof Ast::Var and
  not n instanceof Ast::InstanceVar and
  not n instanceof Ast::ClassVar and
  not n instanceof Ast::Global and
  not n instanceof Ast::Path and
  not n instanceof Ast::StringLiteral and
  not n instanceof Ast::NumberLiteral and
  not n instanceof Ast::StringInterpolation and
  not n instanceof Ast::Call and
  result = "<" + n.getNodeClass() + ">"
}

/** Gets the method `n` is written in. A proc literal is not a method; its body belongs to the method around it. */
Ast::Def enclosingDef(Ast::AstNode n) {
  result = n.getParent+() and
  result.getName() != "->" and
  not exists(Ast::Def nearer |
    nearer = n.getParent+() and nearer.getName() != "->" and result = nearer.getParent+()
  )
}

/** Gets the name of the method `n` is written in, or `(no def)` outside any. */
string scopeName(Ast::AstNode n) {
  result = enclosingDef(n).getName()
  or
  not exists(enclosingDef(n)) and result = "(no def)"
}
