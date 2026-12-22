/**
 * What fixes the host of a URL: the literal text the URL starts with, or
 * a test that lets only named hosts through. Unlike `testGuards`, this
 * reads what the test compares with and which way it points.
 */

import Crystal
import SecuritySyntax
import SecuritySinks
import LocalFlow

/** Gets the value of the constant `p`, where its file sets it exactly once. */
private Ast::AstNode constantValue(Ast::Path p) {
  exists(string name, File f | name = pathName(p) and f = p.getLocation().getFile() |
    result = constantIn(f, name) and
    count(constantIn(f, name)) = 1
  )
}

/** Gets a value the file `f` gives the constant `name`. */
pragma[nomagic]
private Ast::AstNode constantIn(File f, string name) {
  exists(Ast::Assign a |
    name = pathName(a.getTarget()) and f = a.getLocation().getFile() and result = a.getValue()
  )
}

/** Gets the text of `n`, a string literal or a constant that holds one. */
private string fixedText(Ast::AstNode n) {
  result = n.(Ast::StringLiteral).getValue()
  or
  result = constantValue(n).(Ast::StringLiteral).getValue()
}

/** Holds if `text` is the start of a URL and ends its host: `https://example.com/`. */
bindingset[text]
private predicate endsHost(string text) {
  text.regexpMatch("(?s)[A-Za-z][A-Za-z0-9+.-]*://[^/?#@\\\\\\s]+[/?#].*")
}

/** Gets the place in `s` of its first piece that is not fixed text. */
private int firstValue(Ast::StringInterpolation s) {
  result = min(int i | exists(s.getExpressions(i)) and not exists(fixedText(s.getExpressions(i))))
}

/** Holds if `s` starts with fixed text that ends its host, so a value pasted later cannot change it. */
predicate hasFixedHost(Ast::StringInterpolation s) {
  endsHost(concat(int i | i < firstValue(s) | fixedText(s.getExpressions(i)) order by i))
}

/** Gets a regex piece for a class of host characters, repeated: `[a-z0-9-]+`. */
private string hostClass() {
  result =
    "\\[([A-Za-z0-9_.]|[a-z]-[a-z]|[A-Z]-[A-Z]|[0-9]-[0-9]|\\\\[wd.])+-?\\](\\+|\\{[0-9]+(,[0-9]*)?\\})"
}

/** Gets a regex piece for a literal label, or a group of them: `example`, `(?:a|b\.c)`. */
private string hostLabel() {
  result =
    "([A-Za-z0-9-]+|\\(\\?:[A-Za-z0-9-]+(\\\\\\.[A-Za-z0-9-]+)*(\\|[A-Za-z0-9-]+(\\\\\\.[A-Za-z0-9-]+)*)*\\))"
}

/**
 * Holds if `r` lets through only hosts under a name it spells out: it runs
 * from `\A` to `\z` and ends in two or more literal labels. A name that
 * anyone can register under, such as `co\.uk`, is taken for a fixed one.
 */
private predicate fixesHost(Ast::RegexLiteral r) {
  r.getOptions() = ["None", "IGNORE_CASE"] and
  r.getValue()
      .(Ast::StringLiteral)
      .getValue()
      .regexpMatch("\\\\A((" + hostClass() + "|[A-Za-z0-9-]+)\\\\\\.)*" + hostLabel() + "(\\\\\\." +
          hostLabel() + ")+\\\\z")
}

/** Holds if `n` is a list of names the program holds: a constant, or an array or tuple of string literals. */
private predicate isNameList(Ast::AstNode n) {
  n instanceof Ast::Path and not exists(fixedText(n))
  or
  exists(n.(Ast::ArrayLiteral).getElements(0)) and
  forall(Ast::AstNode e | e = n.(Ast::ArrayLiteral).getElements(_) |
    e instanceof Ast::StringLiteral
  )
  or
  exists(n.(Ast::TupleLiteral).getElements(0)) and
  forall(Ast::AstNode e | e = n.(Ast::TupleLiteral).getElements(_) |
    e instanceof Ast::StringLiteral
  )
}

/** Gets the name a test of `n` clears: `keyOf`, and for a test of `x.host`, `x` too. */
private string testedKey(Ast::AstNode n) {
  result = keyOf(n)
  or
  exists(Ast::Call c | c = n |
    c.getName() = "host" and not exists(c.getArgs(0)) and result = c.getObj().(Ast::Var).getName()
    or
    c.getName() = "not_nil!" and result = testedKey(c.getObj())
  )
}

/** Holds if `test` answering `answer` means that `key` names a host the program holds. */
private predicate hostTest(Ast::Call test, string key, boolean answer) {
  key = testedKey(test.getObj()) and
  exists(Ast::AstNode with | with = test.getArgs(0) |
    (fixesHost(with) or fixesHost(constantValue(with))) and
    (
      test.getName() = ["matches?", "=~"] and answer = true
      or
      test.getName() = "!~" and answer = false
    )
    or
    exists(fixedText(with)) and
    (
      test.getName() = "==" and answer = true
      or
      test.getName() = "!=" and answer = false
    )
    or
    test.getName() = "starts_with?" and
    not exists(test.getArgs(1)) and
    endsHost(fixedText(with)) and
    answer = true
    or
    test.getName() = "in?" and
    (
      isNameList(with) and not exists(test.getArgs(1))
      or
      forall(Ast::AstNode a | a = test.getArgs(_) | a instanceof Ast::StringLiteral)
    ) and
    answer = true
  )
  or
  test.getName() = "includes?" and
  isNameList(test.getObj()) and
  key = testedKey(test.getArgs(0)) and
  answer = true
}

/** Holds if the condition `n` answering `answer` means that `key` names a host the program holds. */
private predicate hostCondition(Ast::AstNode n, string key, boolean answer) {
  hostTest(n, key, answer)
  or
  hostCondition(n.(Ast::Not).getExp(), key, answer.booleanNot())
  or
  // Parentheses.
  not exists(n.(Ast::Expressions).getExpressions(1)) and
  hostCondition(n.(Ast::Expressions).getExpressions(0), key, answer)
  or
  answer = true and
  hostCondition([n.(Ast::And).getLeft(), n.(Ast::And).getRight()], key, true)
  or
  answer = false and
  hostCondition([n.(Ast::Or).getLeft(), n.(Ast::Or).getRight()], key, false)
  or
  // Either side answering so is enough only where both mean it.
  hostCondition(n.(Ast::BinaryOp).getLeft(), key, answer) and
  hostCondition(n.(Ast::BinaryOp).getRight(), key, answer)
}

/** Gets the branch `g` runs when its condition answers `answer`. */
private Ast::AstNode branchFor(Ast::AstNode g, boolean answer) {
  answer = true and result = [g.(Ast::If).getThen(), g.(Ast::Unless).getElse()]
  or
  answer = false and result = [g.(Ast::If).getElse(), g.(Ast::Unless).getThen()]
}

/**
 * Holds if `n` runs only after `test` has shown that `key` names a host
 * the program holds: it is in the branch that answer picks, or it comes
 * after an `if` or `unless` whose other branch stops.
 */
pragma[nomagic]
private predicate runsAfterHostTest(Ast::AstNode n, Ast::AstNode test, string key) {
  exists(Ast::AstNode g, boolean answer |
    test = [g.(Ast::If).getCond(), g.(Ast::Unless).getCond()] and hostCondition(test, key, answer)
  |
    n = branchFor(g, answer)
    or
    branchStops(branchFor(g, answer.booleanNot())) and
    exists(Ast::Expressions e, int i, int j |
      e.getExpressions(i) = g and e.getExpressions(j) = n and i < j
    )
  )
  or
  exists(Ast::Case c, Ast::When w |
    w = c.getWhens(_) and
    n = w.getBody() and
    test = c.getCond() and
    key = testedKey(test) and
    forex(Ast::AstNode cond | cond = w.getConds(_) | cond instanceof Ast::StringLiteral)
  )
  or
  runsAfterHostTest(n.getParent(), test, key)
}

/** Holds if `n` reads what `key` names, and may stand for its host. */
private predicate readsKey(Ast::AstNode n, string key) { key = keyOf(n) }

/** Holds if `w` sets a part of a URL that is not its host: `uri.query = text`. */
private predicate keepsHost(Ast::Call w) { w.getName() = ["query=", "path=", "fragment="] }

/**
 * Holds if a test before `n` lets it through only with a host the program
 * holds, and nothing in between changes that host (`changedBetweenBy`).
 */
predicate isHostGuarded(Ast::AstNode n) {
  exists(Ast::AstNode test, string key |
    readsKey(n, key) and
    runsAfterHostTest(n, test, key) and
    not exists(Ast::AstNode change |
      changedBetweenBy(test, localOfKey(key), n, change) and
      not keepsHost(change)
    )
  )
}

/** Gets the last name of `n`, a path or a generic type: `Page` of `Shop::Page(T)`. */
private string typeName(Ast::AstNode n) {
  result = pathName(n).regexpCapture("(?:.*::)?([^:]+)", 1)
  or
  result = typeName(n.(Ast::Generic).getName())
}

/** Gets the name of the class or module `t`. */
private string nameOfType(Ast::AstNode t) {
  result = typeName([t.(Ast::ClassDef).getName(), t.(Ast::ModuleDef).getName()])
}

/** Gets the name of a class or module that the class or module `t` inherits from or includes. */
private string parentOfType(Ast::AstNode t) {
  result = typeName(t.(Ast::ClassDef).getSuperclass())
  or
  exists(Ast::Include i | typeAround(i) = t and result = typeName(i.getName()))
}

/** Holds if `t` is a class or module called `name`, or one that inherits from it or includes it, in any file. */
private predicate isUnder(Ast::AstNode t, string name) {
  name = nameOfType(t)
  or
  exists(string parent | parent = parentOfType(t) and name = parent)
  or
  exists(Ast::AstNode between | isUnder(between, name) and parentOfType(t) = nameOfType(between))
}

/** Holds if the call `c` may run the method `d`: `reaches`, or a method of that name in a type under the same one. */
private predicate mayRun(Ast::Call c, Ast::Def d) {
  reaches(c, d)
  or
  reaches(c, _) and
  d.getName() = c.getName() and
  isUnder(typeAround(d), nameOfType(typeAround(c)))
}

/** Holds if `n` is a URL whose host the program fixes, by its own text or by a test before it. */
private predicate hasFixedHostHere(Ast::AstNode n) {
  endsHost(fixedText(n))
  or
  hasFixedHost(n)
  or
  isHostGuarded(n)
  or
  n.(Ast::Call).getName() = ["to_s", "not_nil!"] and isHostGuarded(n.(Ast::Call).getObj())
}

/** Holds if `v` is a local, not a parameter of its method or of a block around it, that its method sets only to URLs `hasFixedHostHere` holds for. */
private predicate isFixedHostLocal(Ast::Var v) {
  exists(string name, Ast::Def d | name = v.getName() and d = scopeOf(v) |
    not d.getArgs(_).getName() = name and
    not exists(Ast::Block b | b.getArgs(_).(Ast::Var).getName() = name and b = v.getParent+()) and
    exists(Ast::AstNode w | writes(w, name, _, true) and scopeOf(w) = d and startsBefore(w, v)) and
    forall(Ast::AstNode w, Ast::AstNode value | writes(w, name, value, true) and scopeOf(w) = d |
      hasFixedHostHere(value)
    )
  )
}

/** Gets a value the method `d` can give back, with each branch of an `if`, `unless` or `case` taken apart. */
private Ast::AstNode givenBack(Ast::Def d) {
  givesBack(d, result)
  or
  exists(Ast::AstNode whole | whole = givenBack(d) |
    exists(Ast::Expressions e, int last |
      e = whole and last = max(int i | exists(e.getExpressions(i)))
    |
      result = e.getExpressions(last)
    )
    or
    result =
      [branchFor(whole, _), whole.(Ast::Case).getWhens(_).getBody(), whole.(Ast::Case).getElse()]
  )
}

/** Holds if `n` gives nothing back itself: what is in it is listed apart, it is nil, or it stops the method. */
private predicate givesNoUrl(Ast::AstNode n) {
  n instanceof Ast::Expressions
  or
  n instanceof Ast::If
  or
  n instanceof Ast::Unless
  or
  n instanceof Ast::Case
  or
  n instanceof Ast::Return
  or
  n instanceof Ast::NilLiteral
  or
  n instanceof Ast::Nop
  or
  n.(Ast::Call).getName() = "raise" and not exists(n.(Ast::Call).getObj())
}

/** Holds if every URL the method `d` gives back has a host the program fixes, and it gives one back. */
private predicate givesFixedHost(Ast::Def d) {
  forex(Ast::AstNode n | n = givenBack(d) and not givesNoUrl(n) |
    hasFixedHostHere(n) or isFixedHostLocal(n)
  )
}

/**
 * Holds if `c` calls a helper method of its own class, and every method it
 * may run gives back only URLs whose host the program fixes. What the
 * helper was given is then not in the host. A method this cannot read to
 * its end is no stop: one that yields, one that keeps the URL in an
 * instance variable, or one in another file.
 */
predicate isFixedHostCall(Ast::Call c) {
  reaches(c, _) and
  forall(Ast::Def d | mayRun(c, d) | givesFixedHost(d))
}
