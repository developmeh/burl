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

// Scopes (plan 2818, the scope unit). Inside a method the method holds
// its locals, blocks and all. Outside any method a block holds its own:
// a local first written in a block is that block's, as in Crystal, and
// two blocks that each write `id` first have two locals.
/** Holds if `n` is a method. A proc literal's `Def` is not one: its body belongs to the method around it. */
predicate isMethod(Ast::AstNode n) { n.(Ast::Def).getName() != "->" }

/** Holds if `n` is written inside a method. */
pragma[nomagic]
private predicate inMethod(Ast::AstNode n) {
  exists(Ast::AstNode parent | parent = n.getParent() | isMethod(parent) or inMethod(parent))
}

/** Holds if `n` is a block that is in no method: outside methods, a block holds locals of its own. */
predicate isOuterBlock(Ast::Block n) { not inMethod(n) }

/** Holds if `n` holds locals: a method, a file's root, or a block that is in no method. */
private predicate holdsLocals(Ast::AstNode n) {
  isMethod(n) or not exists(n.getParent()) or isOuterBlock(n)
}

/**
 * Gets the nearest thing around `n` that holds locals: the method `n` is
 * in; outside any method, the nearest block around `n`, or the file's
 * root. A block's parameters are in the block. Which of these a local
 * belongs to is `localScope`, below: a block also reads and
 * writes the locals of the code around it.
 */
pragma[nomagic]
Ast::AstNode scopeOf(Ast::AstNode n) {
  not exists(n.getParent()) and result = n
  or
  exists(Ast::AstNode parent | parent = n.getParent() |
    holdsLocals(parent) and result = parent
    or
    not holdsLocals(parent) and result = scopeOf(parent)
  )
}

/**
 * Gets `scopeOf(n)`, or a block or the root around it: every place whose
 * locals `n` can read. It never leaves a method.
 */
pragma[nomagic]
Ast::AstNode scopeAround(Ast::AstNode n) {
  result = scopeOf(n)
  or
  exists(Ast::AstNode inner | inner = scopeAround(n) |
    not isMethod(inner) and exists(inner.getParent()) and result = scopeOf(inner)
  )
}

// Text the source fixes (plan 2542, follow-up A).
/** Gets the last name of the constant or type `p`: `C` for `A::B::C`. */
string lastName(Ast::Path p) { result = p.getNames(max(int i | exists(p.getNames(i)))) }

/** Gets the value a body gives: its last statement, or the body itself when it is one. */
Ast::AstNode bodyValue(Ast::AstNode body) {
  result =
    body.(Ast::Expressions)
        .getExpressions(max(int i | exists(body.(Ast::Expressions).getExpressions(i))))
  or
  not body instanceof Ast::Expressions and result = body
}

// Numbers (plan 2542, N4).
/** Holds if `name` is a method that gives back a number or a Bool, whatever it is called on. */
bindingset[name]
predicate givesNumberOrBool(string name) {
  name.regexpMatch("to_[iuf](8|16|32|64|128)?\\??") or
  name =
    [
      "size", "bytesize", "count", "hash", "ord", "to_unix", "to_unix_ms", "==", "!=", "<", ">",
      "<=", ">=", "<=>", "=~", "!~", "!", "empty?", "blank?", "nil?", "starts_with?", "ends_with?",
      "includes?", "matches?", "valid?", "exists?", "file?", "directory?", "in?", "any?", "all?",
      "none?", "is_a?", "responds_to?"
    ]
}

/** Holds if `n` is `value.as(T)` or `value.as?(T)` with a number type or Bool for `T`. */
predicate castToNumberOrBool(Ast::AstNode n) {
  exists(Ast::AstNode to | to = [n.(Ast::Cast).getTo(), n.(Ast::NilableCast).getTo()] |
    pathName(to).regexpMatch("(::)?(U?Int(8|16|32|64|128)|Float(32|64)|Bool)")
  )
}

/**
 * Holds if `t`, a type as written, is a number type or Bool (`Int64`,
 * `Int`, `UInt8`, `Float64`, `Bool`), or a union of those and `Nil`
 * (`Int64?`).
 */
predicate isNumberType(Ast::AstNode t) {
  pathName(t).regexpMatch("(::)?(U?Int(8|16|32|64|128)?|Float(32|64)?|Bool)")
  or
  exists(Ast::Union u | u = t |
    forall(Ast::AstNode m | m = u.getTypes(_) |
      isNumberType(m) or pathName(m).regexpMatch("(::)?Nil")
    )
  )
}

/** Holds if the method `d` gives the local or parameter `name` a value anywhere, or has a block parameter of that name. */
private predicate setsInDef(Ast::Def d, string name) {
  exists(Ast::Assign a | a.getTarget().(Ast::Var).getName() = name and enclosingDef(a) = d)
  or
  exists(Ast::OpAssign a | a.getTarget().(Ast::Var).getName() = name and enclosingDef(a) = d)
  or
  exists(Ast::MultiAssign m | m.getTargets(_).(Ast::Var).getName() = name and enclosingDef(m) = d)
  or
  exists(Ast::Block b | b.getArgs(_).(Ast::Var).getName() = name and enclosingDef(b) = d)
}

/**
 * Holds if `v` reads a parameter with a number type as its restriction
 * (`pid : Int64`, `own : Int64?`) that its method never gives another value.
 */
private predicate isNumberParameter(Ast::Var v) {
  exists(Ast::Def d, Ast::Arg a | d = enclosingDef(v) and a = d.getArgs(_) |
    a.getName() = v.getName() and
    isNumberType(a.getRestriction()) and
    not setsInDef(d, v.getName())
  )
}

/** Holds if `v` reads a local its method declares with a number type: `ms : Int32 = ...`, which the compiler keeps to that type. */
private predicate isDeclaredNumberLocal(Ast::Var v) {
  exists(Ast::TypeDeclaration t |
    enclosingDef(t) = enclosingDef(v) and
    t.getVar().(Ast::Var).getName() = v.getName() and
    isNumberType(t.getDeclaredType())
  )
}

/** Holds if every constant whose last name is `name` is assigned a number literal, and there is one. */
private predicate isNumberConstantName(string name) {
  exists(Ast::Assign a |
    name = lastName(a.getTarget()) and a.getValue() instanceof Ast::NumberLiteral
  ) and
  not exists(Ast::Assign a |
    name = lastName(a.getTarget()) and not a.getValue() instanceof Ast::NumberLiteral
  )
}

/**
 * Holds if `n` is a number or a Bool whatever the program is given: a
 * number literal, a call that gives back one (`to_i`, `size`, ...), a
 * cast to one, a parameter restricted to a number type that its method
 * never gives another value, a local declared with a number type, a
 * constant every assignment of which is a number literal, arithmetic on
 * these, or `to_s` of one of these.
 */
predicate isNumber(Ast::AstNode n) {
  n instanceof Ast::NumberLiteral
  or
  givesNumberOrBool(n.(Ast::Call).getName())
  or
  castToNumberOrBool(n)
  or
  isNumberParameter(n)
  or
  isDeclaredNumberLocal(n)
  or
  isNumberConstantName(lastName(n))
  or
  exists(Ast::Call c | c = n |
    c.getName() = ["+", "-", "*", "/", "//", "%", "**"] and
    isNumber(c.getObj()) and
    (
      isNumber(c.getArgs(0)) and not exists(c.getArgs(1))
      or
      not exists(c.getArgs(_))
    )
  )
  or
  exists(Ast::Call c | c = n |
    c.getName() = "to_s" and isNumber(c.getObj()) and not exists(c.getArgs(_))
  )
}

/** Gets the value of the `i`th statement (from 0, in source order) of the method `d` that writes the local `name`: `=`, an operator assignment or `<<`. */
Ast::AstNode localWriteValue(Ast::Def d, string name, int i) {
  result =
    rank[i + 1](Ast::AstNode value, Ast::AstNode w |
      enclosingDef(w) = d and
      (
        w.(Ast::Assign).getTarget().(Ast::Var).getName() = name and
        value = w.(Ast::Assign).getValue()
        or
        w.(Ast::OpAssign).getTarget().(Ast::Var).getName() = name and
        value = w.(Ast::OpAssign).getValue()
        or
        w.(Ast::Call).getName() = "<<" and
        w.(Ast::Call).getObj().(Ast::Var).getName() = name and
        value = w.(Ast::Call).getArgs(0)
      )
    |
      value order by w.getLocation().getStartLine(), w.getLocation().getStartColumn()
    )
}

/** Holds if every write of the local `name` in `d` from the `i`th on gives fixed text. */
private predicate fixedWritesFrom(Ast::Def d, string name, int i) {
  exists(localWriteValue(d, name, _)) and
  i = count(int j | exists(localWriteValue(d, name, j)))
  or
  isFixedTextCandidate(localWriteValue(d, name, i)) and fixedWritesFrom(d, name, i + 1)
}

/**
 * Holds if `v` reads a local, not a parameter, that its method assigns,
 * and every `=`, operator assignment and `<<` of it there gives fixed
 * text. A local also written by a multiple assignment, or with a block
 * parameter of its name, is not one.
 */
private predicate isFixedTextLocal(Ast::Var v) {
  exists(Ast::Def d, string name | d = enclosingDef(v) and name = v.getName() |
    not d.getArgs(_).getName() = name and
    exists(Ast::Assign a | a.getTarget().(Ast::Var).getName() = name and enclosingDef(a) = d) and
    not exists(Ast::MultiAssign m |
      m.getTargets(_).(Ast::Var).getName() = name and enclosingDef(m) = d
    ) and
    not exists(Ast::Block b | b.getArgs(_).(Ast::Var).getName() = name and enclosingDef(b) = d) and
    fixedWritesFrom(d, name, 0)
  )
}

// Methods every value of which is fixed text (plan 2542, N2).
/** Gets the `i`th (from 0) def named `name` in the database, in file and line order. */
private Ast::Def defNamed(string name, int i) {
  result =
    rank[i + 1](Ast::Def d |
      d.getName() = name and name != "->"
    |
      d
      order by
        d.getLocation().getFile().getAbsolutePath(), d.getLocation().getStartLine(),
        d.getLocation().getStartColumn()
    )
}

/**
 * Gets a value the def `d` can give back: its body's value, what a
 * `return` in it names, or a bare `return` itself, which gives `nil`.
 */
Ast::AstNode defGives(Ast::Def d) {
  result = bodyValue(d.getBody()) and not result instanceof Ast::Return
  or
  exists(Ast::Return r | enclosingDef(r) = d |
    result = r.getExp()
    or
    not exists(r.getExp()) and result = r
  )
}

/** Gets the `i`th (from 0) value `d` can give back, in source order. */
private Ast::AstNode defValue(Ast::Def d, int i) {
  result =
    rank[i + 1](Ast::AstNode v |
      v = defGives(d)
    |
      v
      order by
        v.getLocation().getStartLine(), v.getLocation().getStartColumn(),
        v.getLocation().getEndLine(), v.getLocation().getEndColumn()
    )
}

/** Holds if every value `d` can give back from the `i`th on is fixed text. */
private predicate defValuesFixedFrom(Ast::Def d, int i) {
  exists(defValue(d, _)) and
  i = count(int j | exists(defValue(d, j)))
  or
  isFixedTextCandidate(defValue(d, i)) and defValuesFixedFrom(d, i + 1)
}

/** Holds if every def named `name` from the `i`th on gives back only fixed text. */
private predicate defsFixedFrom(string name, int i) {
  exists(defNamed(name, _)) and
  i = count(int j | exists(defNamed(name, j)))
  or
  defValuesFixedFrom(defNamed(name, i), 0) and defsFixedFrom(name, i + 1)
}

/** Holds if `c` is written with no receiver or on `self`, so it can reach a def by its name alone. */
predicate isOwnCall(Ast::Call c) {
  not exists(c.getObj()) or c.getObj().(Ast::Var).getName() = "self"
}

/**
 * Holds if `c` calls, with no receiver or on `self`, a method defined in
 * the same file, and every def of that name in the database gives back
 * only fixed text, at its end and at every `return`.
 */
private predicate isFixedTextCall(Ast::Call c) {
  isOwnCall(c) and
  exists(Ast::Def d |
    d.getName() = c.getName() and d.getLocation().getFile() = c.getLocation().getFile()
  ) and
  defsFixedFrom(c.getName(), 0)
}

// A block over a fixed list (plan 2542, M).
/** Gets element `i` of the array or tuple literal `l`. */
private Ast::AstNode listElement(Ast::AstNode l, int i) {
  result = l.(Ast::ArrayLiteral).getElements(i) or result = l.(Ast::TupleLiteral).getElements(i)
}

/** Holds if every element of the literal `l` from the `i`th on is fixed text. */
private predicate listElementsFixedFrom(Ast::AstNode l, int i) {
  (l instanceof Ast::ArrayLiteral or l instanceof Ast::TupleLiteral) and
  i = count(int j | exists(listElement(l, j)))
  or
  isFixedTextCandidate(listElement(l, i)) and listElementsFixedFrom(l, i + 1)
}

/** Holds if some call anywhere changes a list held by a constant whose last name is `name`: `<<`, `push`, `concat` and the like. */
private predicate isMutatedConstantName(string name) {
  exists(Ast::Call c |
    name = lastName(c.getObj()) and
    c.getName() =
      [
        "<<", "push", "concat", "unshift", "insert", "[]=", "replace", "map!", "fill", "clear",
        "delete", "delete_at", "pop", "shift", "sort!", "reverse!", "uniq!", "compact!", "select!",
        "reject!", "shuffle!", "rotate!"
      ]
  )
}

/**
 * Holds if `n` is a list of fixed text, taking a constant at its best
 * assignment: an array or tuple literal (`%w()` is one) every element of
 * which is fixed text, `F.split(G)` with fixed `F` and `G`, or a constant
 * assigned one of those that no call changes. `reachesUnfixedConstant`
 * checks the constant's other assignments.
 */
private predicate isFixedListCandidate(Ast::AstNode n) {
  listElementsFixedFrom(n, 0)
  or
  exists(Ast::Call s | s = n |
    s.getName() = "split" and
    isFixedTextCandidate(s.getObj()) and
    isFixedTextCandidate(s.getArgs(0)) and
    not exists(s.getArgs(1)) and
    not exists(s.getBlock())
  )
  or
  exists(Ast::Assign a |
    lastName(n) = lastName(a.getTarget()) and isFixedListCandidate(a.getValue())
  ) and
  not isMutatedConstantName(lastName(n))
}

/**
 * Holds if `name` is the last name of a constant some assignment of
 * which is a fixed list, but another is not, or which some call changes.
 */
private predicate isUnfixedListConstantName(string name) {
  exists(Ast::Assign a | name = lastName(a.getTarget()) and isFixedListCandidate(a.getValue())) and
  (
    exists(Ast::Assign a |
      name = lastName(a.getTarget()) and not isFixedListCandidate(a.getValue())
    )
    or
    isMutatedConstantName(name)
  )
}

/** Holds if `c` is `map`, `each` or `flat_map` with a block of exactly one parameter, on a fixed list. */
private predicate isBlockOverFixedList(Ast::Call c) {
  c.getName() = ["map", "each", "flat_map"] and
  isFixedListCandidate(c.getObj()) and
  exists(c.getBlock().getArgs(0)) and
  not exists(c.getBlock().getArgs(1))
}

// A block over a literal hash of fixed text (plan 2542, R1).
/** Holds if every key and value of the hash literal `h` from the `i`th entry on is fixed text. */
private predicate hashEntriesFixedFrom(Ast::HashLiteral h, int i) {
  i = count(int j | exists(h.getEntriesKey(j)))
  or
  isFixedTextCandidate(h.getEntriesKey(i)) and
  isFixedTextCandidate(h.getEntriesValue(i)) and
  hashEntriesFixedFrom(h, i + 1)
}

/** Holds if `c` is `each` with a block of exactly two parameters, a key and a value, on a hash literal of fixed text. */
private predicate isBlockOverFixedHash(Ast::Call c) {
  c.getName() = "each" and
  hashEntriesFixedFrom(c.getObj(), 0) and
  exists(c.getBlock().getArgs(1)) and
  not exists(c.getBlock().getArgs(2))
}

/**
 * Holds if `c` reads a value from a constant hash by any key: `[]`, `[]?`
 * or `fetch` with one argument and no block, on a constant every
 * assignment of which is a hash literal of fixed text, and that no call
 * changes. What it gives back is one of those values or nil, whatever the
 * key is. Constants are matched by their last name, as elsewhere here.
 */
predicate isFixedHashLookup(Ast::Call c) {
  c.getName() = ["[]", "[]?", "fetch"] and
  not exists(c.getArgs(1)) and
  not exists(c.getBlock()) and
  exists(string name | name = lastName(c.getObj()) |
    exists(Ast::Assign a |
      name = lastName(a.getTarget()) and a.getValue() instanceof Ast::HashLiteral
    ) and
    forall(Ast::Assign a | name = lastName(a.getTarget()) | hashEntriesFixedFrom(a.getValue(), 0)) and
    not isMutatedConstantName(name)
  )
}

/**
 * Holds if `v` reads a parameter of a block given to
 * `isBlockOverFixedList` (its one parameter) or `isBlockOverFixedHash`
 * (its key or its value), which nothing in the block gives another value
 * and no inner block hides: an element of a fixed list or hash.
 */
private predicate isFixedListElement(Ast::Var v, Ast::Call c) {
  exists(Ast::Block b, string name, int k |
    (
      isBlockOverFixedList(c) and k = 0
      or
      isBlockOverFixedHash(c) and k = [0, 1]
    ) and
    b = c.getBlock() and
    name = b.getArgs(k).getName() and
    v.getName() = name and
    v = b.getAChild+() and
    not exists(Ast::Block inner | inner = b.getAChild+() and v = inner.getAChild+() |
      inner.getArgs(_).getName() = name
    ) and
    not exists(Ast::Assign a | a = b.getAChild+() | a.getTarget().(Ast::Var).getName() = name) and
    not exists(Ast::OpAssign a | a = b.getAChild+() | a.getTarget().(Ast::Var).getName() = name)
  )
}

// A string method on fixed text (plan 2542, S).
/** Holds if `name` is a String method whose result is built only from its receiver and its arguments. */
private predicate isTextOnlyStringMethod(string name) {
  name =
    [
      "sub", "gsub", "tr", "delete", "squeeze", "strip", "lstrip", "rstrip", "chomp", "downcase",
      "upcase", "capitalize", "ljust", "rjust", "center", "[]"
    ]
}

/** Holds if `n` is a regex literal with nothing pasted into it. */
private predicate isFixedRegex(Ast::AstNode n) {
  n.(Ast::RegexLiteral).getValue() instanceof Ast::StringLiteral
}

/** Holds if every argument of `c` from the `i`th on is fixed text, a number or a fixed regex. */
private predicate stringArgsFixedFrom(Ast::Call c, int i) {
  isTextOnlyStringMethod(c.getName()) and
  i = count(int j | exists(c.getArgs(j)))
  or
  (isFixedTextCandidate(c.getArgs(i)) or isFixedRegex(c.getArgs(i))) and
  stringArgsFixedFrom(c, i + 1)
}

/**
 * Holds if `c` is a String method from a closed list (`sub`, `gsub`, `tr`,
 * `strip`, `downcase`, `[]` and others) called on fixed text with only
 * fixed text, numbers or fixed regexes as arguments, and with no block
 * and no named argument. A hash or named tuple argument is never fixed
 * text, so a replacement given as a mapping is left out.
 */
private predicate isFixedStringMethodCall(Ast::Call c) {
  isTextOnlyStringMethod(c.getName()) and
  isFixedTextCandidate(c.getObj()) and
  not exists(c.getBlock()) and
  not exists(c.getNamedArgs(_)) and
  stringArgsFixedFrom(c, 0)
}

// A private parameter every call fills with fixed text (plan 2542, N3).
/** Holds if `d` is written `private def`. */
private predicate isPrivateDef(Ast::Def d) {
  exists(Ast::VisibilityModifier m | m.getExp() = d and m.getModifier().regexpMatch("(?i)private"))
}

/**
 * Holds if there is a def named `name`, and every def of that name in the
 * database is private and takes no splat or double splat. A public def of
 * the name, an override in a subclass or a reopened type included, can be
 * called from anywhere, and can reach a private one through `super` or
 * `previous_def`.
 */
private predicate onlyPrivateDefsNamed(string name) {
  exists(Ast::Def d | d.getName() = name) and
  forall(Ast::Def d | d.getName() = name |
    isPrivateDef(d) and not exists(d.getSplatIndex()) and not exists(d.getDoubleSplat())
  )
}

/** Holds if some call named `name` passes a splat or a double splat, or a proc pointer names it. */
private predicate isCalledOpaquely(string name) {
  exists(Ast::Call c | c.getName() = name |
    c.getArgs(_) instanceof Ast::Splat or c.getArgs(_) instanceof Ast::DoubleSplat
  )
  or
  exists(Ast::ProcPointer p | p.getName() = name)
}

/** Gets the `i`th (from 0) call named `name` in the database, in file and line order. */
private Ast::Call callNamed(string name, int i) {
  result =
    rank[i + 1](Ast::Call c |
      c.getName() = name
    |
      c
      order by
        c.getLocation().getFile().getAbsolutePath(), c.getLocation().getStartLine(),
        c.getLocation().getStartColumn()
    )
}

/**
 * Gets what the call `c` gives the parameter at place `k` of `d`: the
 * argument at that place, the named argument of its name, or, when `c`
 * gives neither, the parameter's default.
 */
private Ast::AstNode passedFor(Ast::Call c, Ast::Def d, int k) {
  c.getName() = d.getName() and
  isN3Param(d, k) and
  exists(Ast::Arg p | p = d.getArgs(k) |
    result = c.getArgs(k)
    or
    exists(Ast::NamedArgument a | a = c.getNamedArgs(_) and a.getName() = p.getName() |
      result = a.getValue()
    )
    or
    not exists(c.getArgs(k)) and
    not exists(Ast::NamedArgument a | a = c.getNamedArgs(_) and a.getName() = p.getName()) and
    result = p.getDefaultValue()
  )
}

/**
 * Holds if the parameter at place `k` of `d` could be filled only by the
 * calls this database holds: every def of the name is private, none is
 * called with a splat or named by a proc pointer, and `d` never gives
 * the parameter another value. Read before any call is looked at, so the
 * calls of other methods are never walked.
 */
private predicate isN3Param(Ast::Def d, int k) {
  exists(d.getArgs(k)) and
  onlyPrivateDefsNamed(d.getName()) and
  not isCalledOpaquely(d.getName()) and
  not setsInDef(d, d.getArgs(k).getName())
}

private predicate callsFillFixedFrom(Ast::Def d, int k, int i) {
  isN3Param(d, k) and
  exists(callNamed(d.getName(), _)) and
  i = count(int j | exists(callNamed(d.getName(), j)))
  or
  isN3Param(d, k) and
  isFixedTextCandidate(passedFor(callNamed(d.getName(), i), d, k)) and
  callsFillFixedFrom(d, k, i + 1)
}

/**
 * Holds if `v` reads a parameter of a private method that the method
 * never gives another value, when every def of that name is private and
 * every call of that name in the database gives that parameter fixed
 * text, by place, by name or by its default. No call may pass a splat,
 * and no proc pointer may name the method.
 */
private predicate isFixedTextParameter(Ast::Var v) {
  exists(Ast::Def d, int k | d = enclosingDef(v) and d.getArgs(k).getName() = v.getName() |
    callsFillFixedFrom(d, k, 0)
  )
}

// A fixed fragment repeated (plan 2542, N1).
/**
 * Holds if `n` is a list of copies of one piece of fixed text:
 * `Array.new(count, F)`, with no block, or `xs.map { F }`, whose block
 * gives fixed text F whatever element it is given.
 */
private predicate isRepeatedFixedList(Ast::Call n) {
  isCallOn(n, "Array", "new") and
  isFixedTextCandidate(n.getArgs(1)) and
  not exists(n.getArgs(2)) and
  not exists(n.getBlock())
  or
  n.getName() = "map" and
  not exists(n.getArgs(_)) and
  isFixedTextCandidate(bodyValue(n.getBlock().getBody()))
}

/**
 * Holds if `n` joins copies of one piece of fixed text with a fixed
 * separator: `Array.new(ids.size, "?").join(", ")` or
 * `slice.map { "?" }.join(", ")`. How many copies depends on the
 * program; what each says does not.
 */
private predicate isRepeatedFixedText(Ast::Call n) {
  n.getName() = "join" and
  isRepeatedFixedList(n.getObj()) and
  (not exists(n.getArgs(0)) or isFixedTextCandidate(n.getArgs(0))) and
  not exists(n.getArgs(1)) and
  not exists(n.getBlock())
}

/** Holds if every piece of `s` from `i` on is fixed text. */
private predicate fixedPiecesFrom(Ast::StringInterpolation s, int i) {
  i = count(int j | exists(s.getExpressions(j)))
  or
  isFixedTextCandidate(s.getExpressions(i)) and fixedPiecesFrom(s, i + 1)
}

/** Holds if every `when` of `c` from `i` on gives fixed text. */
private predicate fixedWhensFrom(Ast::Case c, int i) {
  i = count(int j | exists(c.getWhens(j)))
  or
  isFixedTextCandidate(bodyValue(c.getWhens(i).getBody())) and fixedWhensFrom(c, i + 1)
}

/**
 * Holds if some constant whose last name is `name` is assigned fixed text.
 * Only a step toward `isFixedTextConstantName`, which also asks that no
 * assignment of that name is anything else.
 */
private predicate fixedTextConstantCandidate(string name) {
  exists(Ast::Assign a | name = lastName(a.getTarget()) and isFixedTextCandidate(a.getValue()))
}

/** Holds if `n` is fixed text, taking a constant at its best assignment. */
private predicate isFixedTextCandidate(Ast::AstNode n) {
  n instanceof Ast::StringLiteral
  or
  isFixedValue(n)
  or
  isNumber(n)
  or
  isFixedTextLocal(n)
  or
  isFixedTextCall(n)
  or
  isRepeatedFixedText(n)
  or
  isFixedTextParameter(n)
  or
  isFixedStringMethodCall(n)
  or
  isFixedListElement(n, _)
  or
  fixedPiecesFrom(n, 0)
  or
  exists(Ast::Call plus | plus = n |
    plus.getName() = "+" and
    isFixedTextCandidate(plus.getObj()) and
    isFixedTextCandidate(plus.getArgs(0)) and
    not exists(plus.getArgs(1))
  )
  or
  exists(Ast::If i | i = n |
    isFixedTextCandidate(bodyValue(i.getThen())) and isFixedTextCandidate(bodyValue(i.getElse()))
  )
  or
  exists(Ast::Unless u | u = n |
    isFixedTextCandidate(bodyValue(u.getThen())) and isFixedTextCandidate(bodyValue(u.getElse()))
  )
  or
  exists(Ast::Case c | c = n |
    fixedWhensFrom(c, 0) and isFixedTextCandidate(bodyValue(c.getElse()))
  )
  or
  fixedTextConstantCandidate(lastName(n))
}

/**
 * Holds if every constant whose last name is `name` is assigned fixed
 * text, and there is one. Constants are matched by their last name only:
 * `A::TABLE` and `B::TABLE` are one name here.
 */
predicate isFixedTextConstantName(string name) {
  fixedTextConstantCandidate(name) and
  not exists(Ast::Assign a |
    name = lastName(a.getTarget()) and not isFixedTextCandidate(a.getValue())
  )
}

/**
 * Holds if `m` is looked at to decide whether `n` is fixed text: a child
 * of `n`, a value written to the local `n` reads, a value a def of the
 * name `n` calls can give back, or what a call gives the parameter `n`
 * reads. A number is not looked into, since its text is digits whatever it
 * is built from, and neither is the condition of an `if`, `unless` or
 * `case`, which picks a branch and is not pasted.
 */
private predicate fixedTextStep(Ast::AstNode n, Ast::AstNode m) {
  not isNumber(n) and
  (
    m = n.getAChild() and
    not m = n.(Ast::If).getCond() and
    not m = n.(Ast::Unless).getCond() and
    not m = n.(Ast::Case).getCond() and
    not m = n.(Ast::When).getConds(_)
    or
    exists(Ast::Var v | v = n | m = localWriteValue(enclosingDef(v), v.getName(), _))
    or
    exists(Ast::Call c | c = n and isOwnCall(c) | m = defGives(defNamed(c.getName(), _)))
    or
    exists(Ast::Var v, Ast::Def d, int k |
      v = n and
      d = enclosingDef(v) and
      d.getArgs(k).getName() = v.getName() and
      isN3Param(d, k)
    |
      m = passedFor(callNamed(d.getName(), _), d, k)
    )
    or
    exists(Ast::Call c | isFixedListElement(n, c) | m = c.getObj())
  )
}

/**
 * Holds if `n` is text the source fixes: a string literal (a heredoc with
 * nothing pasted into it is one), a number or other literal, a string
 * whose every pasted piece is fixed text, `+` of two such, an `if`,
 * `unless` or `case` whose every branch gives one, a constant every
 * assignment of which is one, a number (`isNumber`), or a local, not a
 * parameter, every write of which in its method is one, or a call with no
 * receiver (or on `self`) to a method of the same file, when every def of
 * that name in the database gives back only fixed text. Other calls are
 * not fixed text. A constant is checked at every assignment wherever it
 * is reached: in `n`, in what is written to a local `n` reads, or in what
 * a method `n` calls gives back.
 */
predicate isFixedText(Ast::AstNode n) {
  isFixedTextCandidate(n) and
  not reachesUnfixedConstant(n)
}

/**
 * Holds if a constant that is fixed text only at its best assignment is
 * reached from `n` by `fixedTextStep`, `n` itself included. One set of
 * nodes, found backward from those constants, rather than every pair of
 * a node and what it reaches.
 */
private predicate reachesUnfixedConstant(Ast::AstNode n) {
  exists(Ast::Path p | p = n | isFixedTextCandidate(p) and not isFixedTextConstantName(lastName(p)))
  or
  exists(Ast::Path p | p = n | isUnfixedListConstantName(lastName(p)))
  or
  exists(Ast::AstNode m | fixedTextStep(n, m) and reachesUnfixedConstant(m))
}

/**
 * Holds if the text of `n`, fixed text (`isFixedText`), has digits in it that
 * a number other than a literal gives. What `n` gives a method of its own
 * as an argument is not in the text, so it is not looked at.
 */
private predicate pastesNumber(Ast::AstNode n) {
  isNumber(n) and not n instanceof Ast::NumberLiteral
  or
  exists(Ast::AstNode m |
    fixedTextStep(n, m) and
    not (isOwnCall(n) and m = n.getAChild()) and
    pastesNumber(m)
  )
}

/** Holds if `n` is fixed text (`isFixedText`) with no number pasted into it: digits alone can name a host. */
predicate isFixedTextWithoutNumber(Ast::AstNode n) {
  isFixedText(n) and
  not pastesNumber(n)
}

// Locals: what gives one a value, and which scope it belongs to (plan
// 2818, the scope unit). Here, not in LocalFlow.qll, so that the guard
// rules of SecuritySinks.qll read them too.
/** Holds if `a` starts before `b` in the file. */
bindingset[a, b]
predicate startsBefore(Ast::AstNode a, Ast::AstNode b) {
  exists(Location la, Location lb | la = a.getLocation() and lb = b.getLocation() |
    la.getStartLine() < lb.getStartLine()
    or
    la.getStartLine() = lb.getStartLine() and la.getStartColumn() < lb.getStartColumn()
  )
}

/**
 * Holds if the statement `w` gives the local `name` the value `value`.
 * `replaces` is false where the local keeps what it held: `x += value` and
 * `x << value`.
 */
predicate writes(Ast::AstNode w, string name, Ast::AstNode value, boolean replaces) {
  exists(Ast::Assign a | a = w |
    name = a.getTarget().(Ast::Var).getName() and value = a.getValue() and replaces = true
  )
  or
  exists(Ast::OpAssign a | a = w |
    name = a.getTarget().(Ast::Var).getName() and value = a.getValue() and replaces = false
  )
  or
  exists(Ast::MultiAssign m, int i | m = w and replaces = true |
    name = m.getTargets(i).(Ast::Var).getName() and
    (
      value = m.getValues(i) and count(m.getValues(_)) = count(m.getTargets(_))
      or
      // `a, b = pair`: each local gets a piece of the one value.
      value = m.getValues(0) and count(m.getValues(_)) = 1
    )
  )
  or
  exists(Ast::Call c | c = w and c.getName() = "<<" |
    name = c.getObj().(Ast::Var).getName() and value = c.getArgs(0) and replaces = false
  )
}

/** Holds if the block `b` has a parameter called `name`. */
pragma[nomagic]
private predicate blockWithParameter(Ast::Block b, string name) {
  isOuterBlock(b) and b.getArgs(_).(Ast::Var).getName() = name
}

/** Holds if a statement directly in `scope`, a block in no method or a file's root, gives the local `name` a value: `w`. */
pragma[nomagic]
private predicate writtenDirectlyIn(Ast::AstNode scope, string name, Ast::AstNode w) {
  writes(w, name, _, _) and scope = scopeOf(w) and not isMethod(scope)
}

/** Holds if `n`, outside any method, reads or writes a local called `name`. */
pragma[nomagic]
private predicate namesOuterLocal(Ast::AstNode n, string name) {
  (writes(n, name, _, _) or n.(Ast::Var).getName() = name) and
  not isMethod(scopeOf(n))
}

/** Gets the nearest block around `n` that has a parameter called `name`: that parameter is what `name` means at `n`. */
pragma[nomagic]
private Ast::Block parameterBlock(Ast::AstNode n, string name) {
  namesOuterLocal(n, name) and
  result = scopeAround(n) and
  blockWithParameter(result, name) and
  not exists(Ast::Block nearer |
    nearer = scopeAround(n) and
    blockWithParameter(nearer, name) and
    nearer != result and
    result = scopeAround(nearer)
  )
}

/** Holds if `scope`, around `n`, has a statement directly in it and before `n` that gives the local `name` a value. */
pragma[nomagic]
private predicate writtenBefore(Ast::AstNode n, string name, Ast::AstNode scope) {
  namesOuterLocal(n, name) and
  scope = scopeAround(n) and
  exists(Ast::AstNode w | writtenDirectlyIn(scope, name, w) and startsBefore(w, n))
}

/**
 * Gets the scope the local `name` belongs to where `n` reads or writes
 * it. Inside a method, the method. Outside any: the nearest block around
 * `n` with a parameter of that name; with none, the outermost of the
 * root and the blocks around `n` that gave `name` a value before `n`, in
 * a statement of its own; with none of those, the nearest block around
 * `n`, or the root. So a local the code around a block wrote first is
 * shared with the block, and one a block writes first is the block's.
 */
pragma[nomagic]
Ast::AstNode localScope(Ast::AstNode n, string name) {
  (writes(n, name, _, _) or n.(Ast::Var).getName() = name) and
  isMethod(scopeOf(n)) and
  result = scopeOf(n)
  or
  result = parameterBlock(n, name)
  or
  namesOuterLocal(n, name) and
  not exists(parameterBlock(n, name)) and
  (
    writtenBefore(n, name, result) and
    not exists(Ast::AstNode outer |
      writtenBefore(n, name, outer) and outer != result and outer = scopeAround(result)
    )
    or
    not writtenBefore(n, name, _) and result = scopeOf(n)
  )
}

// What can change a checked value between its check and its use (plan
// 2818, the scope unit, change B). One place for the path and SQL guards
// of SecuritySinks.qll and for any other guard that reads a local.
/**
 * Holds if the statement `w` may change what the local `name` holds, or
 * what a getter on it gives: a write (`writes`), a setter called on it
 * (`record.label = x`, `list[0] = x`), a call on it whose name ends in
 * `!` other than `not_nil!` (`name.gsub!`), `concat` or `<<`.
 */
pragma[nomagic]
predicate changes(Ast::AstNode w, string name) {
  writes(w, name, _, _)
  or
  exists(Ast::Call c | c = w and name = c.getObj().(Ast::Var).getName() |
    c.getName().regexpMatch("[a-z_][A-Za-z0-9_]*=") or
    c.getName() = "[]=" or
    c.getName().regexpMatch("[a-z_][A-Za-z0-9_]*!") and c.getName() != "not_nil!" or
    c.getName() = ["concat", "<<"]
  )
}

/**
 * Holds if `w` changes the local `name` (`changes`) inside the method `d`.
 * A relation of its own, so that a check is joined to the changes of its
 * method by the method and the name, and not to every node of its file.
 */
pragma[nomagic]
private predicate changeInMethod(Ast::AstNode w, string name, Ast::Def d) {
  changes(w, name) and d = enclosingDef(w)
}

/** Holds if `w` changes the local `name` (`changes`) outside any method, in the file `f`. */
pragma[nomagic]
private predicate changeInScript(Ast::AstNode w, string name, File f) {
  changes(w, name) and not exists(enclosingDef(w)) and f = w.getLocation().getFile()
}

/** Holds if `w` changes the local `name` in the method `test` is in, or, with `test` outside any method, outside any method of its file. */
bindingset[test, name]
pragma[inline_late]
private predicate changeNear(Ast::AstNode test, string name, Ast::AstNode w) {
  changeInMethod(w, name, enclosingDef(test))
  or
  not exists(enclosingDef(test)) and changeInScript(w, name, test.getLocation().getFile())
}

/** Gets the scope of the local `name` that the statement `w` changes (`changes`). */
pragma[nomagic]
private Ast::AstNode changedLocalScope(Ast::AstNode w, string name) {
  changes(w, name) and
  (result = localScope(w, name) or result = localScope(w.(Ast::Call).getObj(), name))
}

/**
 * Holds if the local `name` may hold another value at `use` than it held
 * at `test`, which comes first:
 *
 * - a statement between the two changes it (`changes`), in a branch or
 *   block or not. A statement that holds `use` does not count.
 * - `use` is in a block with a parameter called `name` that `test` is not
 *   in: the name means the parameter there.
 * - `use` is in a block outside any method, the local belongs to the code
 *   around that block, and a statement outside the block that does not
 *   come before `test` changes it: the block runs later, so a write after
 *   it in the text can come first.
 *
 * Loop order is not read: a write later in a loop's body than `use` is
 * not seen as coming before it.
 */
bindingset[test, name, use]
predicate changedBetween(Ast::AstNode test, string name, Ast::AstNode use) {
  changedBetweenBy(test, name, use, _)
}

/** Holds as `changedBetween` does, by the statement `change`, or by the block `change` that has the parameter. */
bindingset[test, name, use]
predicate changedBetweenBy(Ast::AstNode test, string name, Ast::AstNode use, Ast::AstNode change) {
  exists(Ast::AstNode w |
    change = w and
    changeNear(test, name, w) and
    startsBefore(test, w) and
    startsBefore(w, use) and
    not w = use.getParent*()
  )
  or
  exists(Ast::Block b |
    change = b and
    b.getArgs(_).(Ast::Var).getName() = name and b = use.getParent+() and not b = test.getParent+()
  )
  or
  exists(Ast::Block b, Ast::Var held, Ast::AstNode w |
    change = w and
    b = scopeOf(use) and
    isOuterBlock(b) and
    held.getName() = name and
    held = use.getAChild*() and
    not localScope(held, name) = b and
    changedLocalScope(w, name) = localScope(held, name) and
    not b = w.getParent+() and
    not startsBefore(w, test)
  )
}

/**
 * Holds if `test` asks only how a value begins or ends, against fixed
 * text: `starts_with?` or `ends_with?` given a string or character
 * literal, or a constant the same file gives one. That says nothing of
 * the rest of the value, so it is no check of a path part. Against
 * anything else, such as `"#{root}/"`, it stays a test: the containment
 * rules read that shape.
 */
predicate isEdgeTestOfFixedText(Ast::Call test) {
  test.getName() = ["starts_with?", "ends_with?"] and
  exists(Ast::AstNode arg | arg = test.getArgs(0) |
    arg instanceof Ast::StringLiteral
    or
    arg instanceof Ast::CharLiteral
    or
    exists(Ast::Assign a, Ast::AstNode value |
      lastName(a.getTarget()) = lastName(arg) and
      a.getLocation().getFile() = test.getLocation().getFile() and
      value = a.getValue() and
      (value instanceof Ast::StringLiteral or value instanceof Ast::CharLiteral)
    )
  )
}

// Code read from the branches of `{% if %}` blocks (plan 2818). The
// extractor reads every branch, and which one is compiled is not known,
// so two branches of one block are alternatives.
/** Holds if `n` is in the code of a branch whose root is `root`. */
pragma[nomagic]
private predicate inBranchCode(Ast::AstNode n, Ast::AstNode root) {
  crystal_macro_branch_code(root, _, _) and n = root
  or
  exists(Ast::AstNode parent | inBranchCode(parent, root) and n.getParent() = parent)
}

/**
 * Holds if `n` is code of the branch `branch` of the block `block`: 0 the
 * code compiled when the condition holds, 1 the other. A node in a block inside that branch is in
 * the branch too.
 */
pragma[nomagic]
predicate inMacroBranch(Ast::AstNode n, Ast::MacroIf block, int branch) {
  exists(Ast::AstNode root |
    inBranchCode(n, root) and crystal_macro_branch_code(root, branch, _) and root.getParent() = block
  )
  or
  exists(Ast::MacroIf inner | inMacroBranch(n, inner, _) |
    branch = 0 and inner = block.getThen().getAChild*()
    or
    branch = 1 and inner = block.getElse().getAChild*()
  )
}

/** Holds if `a` and `b` are in two branches of one `{% if %}` block: only one of them is compiled. */
pragma[nomagic]
predicate inAlternativeBranches(Ast::AstNode a, Ast::AstNode b) {
  exists(Ast::MacroIf block, int i, int j |
    inMacroBranch(a, block, i) and inMacroBranch(b, block, j) and i != j
  )
}

/**
 * Gets what a report says of the place of `n`: nothing for code outside
 * any `{% if %}` block and for code of a `{% begin %}` block, which is
 * always compiled (its condition reads `true`), and for code in a branch
 * the condition of the nearest block around it, as written, inside
 * `not (...)` for the branch taken when it does not hold.
 */
string macroBranchNote(Ast::AstNode n) {
  not inBranchCode(n, _) and result = ""
  or
  exists(Ast::AstNode root, string condition |
    inBranchCode(n, root) and crystal_macro_branch_code(root, _, condition)
  |
    condition = "true" and result = ""
    or
    condition != "true" and result = " In a macro branch, compiled when: " + condition + "."
  )
}
