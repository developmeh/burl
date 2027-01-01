/**
 * @name Which part of App uses which
 * @description Each use of one part's state or methods in another part's code.
 *              A part is what `@[Part("name")]` above `class App` says.
 *              It reads calls, proc pointers and instance variables, and does
 *              not see: a macro call or the body of a macro `for`; methods and
 *              state that `getter`, `property`, `setter` or `delegate` make;
 *              `&.name` on self; `App.name` and `self.class.name`; a call on
 *              another object; a method name that both parts define. So the
 *              list is not complete.
 * @kind table
 * @id crystal/burl/part-uses
 */

import Crystal

/** Holds if `c` is an opening of `class App` that its annotation puts in `part`. */
predicate opening(Ast::ClassDef c, string part) {
  c.getName().getNames(_) = "App" and
  exists(Ast::Annotation a |
    a.getPath().getNames(_) = "Part" and
    a.getParent() = c.getParent() and
    a.getParentIndex() = c.getParentIndex() - 1 and
    part = a.getArgs(0).(Ast::StringLiteral).getValue()
  )
}

predicate isType(Ast::AstNode n) { n instanceof Ast::ClassDef or n instanceof Ast::ModuleDef }

/** Gets the innermost class or module around `n`. */
Ast::AstNode nearestType(Ast::AstNode n) {
  exists(Ast::AstNode p | p = n.getParent() |
    if isType(p) then result = p else result = nearestType(p)
  )
}

/** Holds if `n` is App's own code, not a nested type's, and in `part`. */
predicate inPart(Ast::AstNode n, string part) { opening(nearestType(n), part) }

predicate inDef(Ast::AstNode n) { n.getParent+() instanceof Ast::Def }

predicate writes(Ast::InstanceVar v) {
  v = any(Ast::Assign a).getTarget() or
  v = any(Ast::OpAssign a).getTarget() or
  v = any(Ast::MultiAssign m).getTargets(_) or
  v = any(Ast::TypeDeclaration t).getVar()
}

predicate declares(string part, string name) {
  exists(Ast::InstanceVar v |
    v.getName() = name and writes(v) and not inDef(v) and inPart(v, part)
  )
}

predicate sets(string part, string name) {
  exists(Ast::InstanceVar v | v.getName() = name and writes(v) and inPart(v, part))
}

/**
 * State belongs to the part that declares it. With no declaration, to the
 * window if the window sets it, else to each part that does.
 */
predicate ownsState(string part, string name) {
  declares(part, name)
  or
  not declares(_, name) and
  sets(part, name) and
  (part = "window" or not sets("window", name))
}

predicate definesMethod(string part, string name) {
  exists(Ast::Def d | d.getName() = name and name != "->" and inPart(d, part))
}

predicate use(string kind, string user, string owner, string name, Location l) {
  exists(Ast::InstanceVar v |
    inPart(v, user) and
    name = v.getName() and
    l = v.getLocation() and
    ownsState(owner, name) and
    not ownsState(user, name) and
    if writes(v) then kind = "writes" else kind = "reads"
  )
  or
  exists(Ast::Call c |
    inPart(c, user) and
    name = c.getName() and
    l = c.getLocation() and
    (not exists(c.getObj()) or c.getObj().(Ast::Var).getName() = "self") and
    definesMethod(owner, name) and
    not definesMethod(user, name) and
    kind = "calls"
  )
}

/** Holds if `user` takes a pointer to a method of `owner`, such as `->name`. */
predicate pointer(string user, string owner, string name, Location l) {
  exists(Ast::ProcPointer p |
    inPart(p, user) and
    name = p.getName() and
    l = p.getLocation() and
    (not exists(p.getObj()) or p.getObj().(Ast::Var).getName() = "self") and
    definesMethod(owner, name) and
    not definesMethod(user, name)
  )
}

from string kind, string user, string owner, string name, Location l
where
  (use(kind, user, owner, name, l) or pointer(user, owner, name, l) and kind = "calls") and
  user != owner
select kind, user, owner, name, l.getFile().getRelativePath() as file, l.getStartLine() as line
