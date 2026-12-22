/**
 * Where a value goes (plan 2459, slice 6), read from the syntax tree: from
 * the right of an assignment to the later reads of that local, from a
 * pasted value to its string, from a receiver or an argument to what the
 * call gives back, and between the methods of one class or module.
 * `localStep` is one such step and `flowsTo` is any number of them from a
 * source.
 *
 * It stays near. A call is followed into a method only when it is written
 * with no receiver or on `self` and a method of that name is in the same
 * class or module of the same file; which method a call on another object
 * reaches is not known here. Nothing is followed through an instance
 * variable. It does not know what order branches and loops run in: an
 * assignment counts for every read written after it, until an assignment
 * that always runs replaces it.
 */

import Crystal
import SecuritySyntax
import SecuritySinks

// The predicates below go down the tree from a few starting nodes and
// are marked `nomagic`. Written the short way, with `getParent+()`, the
// CLI pairs every node with every other node of its method first: the
// query took 4 minutes on burl's ui/src that way and takes 40 seconds
// this way (2026-12-13).
/** Holds if `n` is a method. A proc literal's `Def` is not one: its body belongs to the method around it. */
private predicate isMethod(Ast::AstNode n) { n.(Ast::Def).getName() != "->" }

/** Gets what shares its locals with `n`: the method `n` is in, or its file's root outside any. */
pragma[nomagic]
Ast::AstNode scopeOf(Ast::AstNode n) {
  not exists(n.getParent()) and result = n
  or
  exists(Ast::AstNode parent | parent = n.getParent() |
    isMethod(parent) and result = parent
    or
    not isMethod(parent) and result = scopeOf(parent)
  )
}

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

/** Holds if `n` is written inside `w`, a statement that gives a local a value. */
pragma[nomagic]
private predicate insideWrite(Ast::AstNode n, Ast::AstNode w) {
  writes(w, _, _, _) and n.getParent() = w
  or
  exists(Ast::AstNode mid | insideWrite(mid, w) and n.getParent() = mid)
}

/** Holds if `n` is written inside the block `b`. */
pragma[nomagic]
private predicate insideBlock(Ast::AstNode n, Ast::Block b) {
  n.getParent() = b
  or
  exists(Ast::AstNode mid | insideBlock(mid, b) and n.getParent() = mid)
}

/** Holds if `v` is where a local is given a value or declared, not where it is read. */
private predicate isTarget(Ast::Var v) {
  v = any(Ast::Assign a).getTarget() or
  v = any(Ast::OpAssign a).getTarget() or
  v = any(Ast::MultiAssign m).getTargets(_) or
  v = any(Ast::Block b).getArgs(_)
}

/**
 * Holds if `n` runs whenever its method does: it is a statement of the
 * body itself, in no branch, loop or block.
 */
pragma[nomagic]
private predicate alwaysRuns(Ast::AstNode n) {
  not exists(n.getParent())
  or
  exists(Ast::Def d | d.getBody() = n and d.getName() != "->")
  or
  exists(Ast::Expressions e | e.getExpressions(_) = n and alwaysRuns(e))
}

/** Holds if the statement `w`, in `scope`, gives the local `name` a value. */
pragma[nomagic]
private predicate localWrite(Ast::AstNode scope, string name, Ast::AstNode w) {
  writes(w, name, _, _) and scope = scopeOf(w)
}

/** Holds if `read`, in `scope`, reads the local or parameter `name`. */
pragma[nomagic]
private predicate localRead(Ast::AstNode scope, string name, Ast::Var read) {
  read.getName() = name and not isTarget(read) and scope = scopeOf(read)
}

/** Holds if the statement `k`, in `scope`, always runs and gives the local `name` a new value. */
pragma[nomagic]
private predicate replacement(Ast::AstNode scope, string name, Ast::AstNode k) {
  localWrite(scope, name, k) and writes(k, name, _, true) and alwaysRuns(k)
}

/** Holds if the local `name` is given a new value between `start` and `read`, by a statement that always runs. */
bindingset[start, scope, name, read]
private predicate replacedBetween(Ast::AstNode start, Ast::AstNode scope, string name, Ast::Var read) {
  exists(Ast::AstNode k |
    replacement(scope, name, k) and
    startsBefore(start, k) and
    startsBefore(k, read) and
    not insideWrite(read, k)
  )
}

/** Holds if `read` is in a block that has a parameter called `name`, and `w` is outside that block. */
bindingset[w, name, read]
private predicate hiddenByBlock(Ast::AstNode w, string name, Ast::Var read) {
  exists(Ast::Block b |
    b.getArgs(_).(Ast::Var).getName() = name and insideBlock(read, b) and not insideBlock(w, b)
  )
}

/** Holds if `read` reads the local `name`, which the statement `w` gave `value` to. */
pragma[nomagic]
private predicate assignedThenRead(Ast::AstNode w, string name, Ast::AstNode value, Ast::Var read) {
  exists(Ast::AstNode scope |
    localWrite(scope, name, w) and
    writes(w, name, value, _) and
    localRead(scope, name, read) and
    startsBefore(w, read) and
    not insideWrite(read, w) and
    not replacedBetween(w, scope, name, read) and
    not hiddenByBlock(w, name, read)
  )
}

/** Holds if `read` reads the parameter `param` of the method it is in. */
pragma[nomagic]
private predicate parameterRead(Ast::Arg param, Ast::Var read) {
  exists(Ast::Def d, string name |
    param = d.getArgs(_) and
    name = param.getName() and
    localRead(d, name, read) and
    not replacedBetween(param, d, name, read) and
    not hiddenByBlock(param, name, read)
  )
}

/** Holds if `n` is a class or a module. */
private predicate isType(Ast::AstNode n) {
  n instanceof Ast::ClassDef or n instanceof Ast::ModuleDef
}

/** Gets the class or module `n` is written in, the nearest one, or its file's root outside any. */
pragma[nomagic]
Ast::AstNode typeAround(Ast::AstNode n) {
  not exists(n.getParent()) and result = n
  or
  exists(Ast::AstNode parent | parent = n.getParent() |
    isType(parent) and result = parent
    or
    not isType(parent) and result = typeAround(parent)
  )
}

/**
 * Holds if the call `c` is taken to reach the method `d`: it is written
 * with no receiver or on `self`, it has `d`'s name, and both are in the
 * same class or module of the same file. By name, so two methods of one
 * name are both reached.
 */
pragma[nomagic]
private predicate reaches(Ast::Call c, Ast::Def d) {
  (not exists(c.getObj()) or c.getObj().(Ast::Var).getName() = "self") and
  c.getName() = d.getName() and
  d.getName() != "->" and
  typeAround(c) = typeAround(d)
}

/** Holds if the method `d` gives back `value`: its body's value, or what a `return` in it names. */
private predicate givesBack(Ast::Def d, Ast::AstNode value) {
  value = d.getBody()
  or
  exists(Ast::Return r | enclosingDef(r) = d and value = r.getExp())
}

/** Holds if `src` is handed to the parameter `to` of a method its call reaches, or comes back from one as `to`. */
private predicate betweenMethods(Ast::AstNode src, Ast::AstNode to) {
  exists(Ast::Call c, Ast::Def d | reaches(c, d) |
    exists(int i | src = c.getArgs(i) and to = d.getArgs(i))
    or
    exists(Ast::NamedArgument named |
      named = c.getNamedArgs(_) and
      src = named.getValue() and
      to = d.getArgs(_) and
      to.(Ast::Arg).getName() = named.getName()
    )
    or
    to = c and givesBack(d, src)
  )
}

/**
 * Holds if `read` reads the block parameter `param`. A block parameter
 * holds a piece of what the block's call was made on: `list.each do |item|`.
 */
private predicate blockParameter(Ast::AstNode src, Ast::Var to) {
  exists(Ast::Call c | to = c.getBlock().getArgs(_) and src = c.getObj())
  or
  exists(Ast::Block b |
    src = b.getArgs(_) and
    to.getName() = src.(Ast::Var).getName() and
    insideBlock(to, b) and
    not isTarget(to)
  )
}

/** Holds if `c` is a `map` of a block, which gives back what the block gives. */
private predicate givesBlockValue(Ast::Call c) {
  c.getName() = ["map", "map!", "map_with_index", "flat_map", "compact_map"] and exists(c.getBlock())
}

/** Holds if the value of `to` is the value of `src`, or holds it as a part. */
private predicate partOf(Ast::AstNode src, Ast::AstNode to) {
  src = to.(Ast::StringInterpolation).getExpressions(_)
  or
  exists(Ast::Expressions e | e = to |
    src = e.getExpressions(max(int i | exists(e.getExpressions(i))))
  )
  or
  src = [to.(Ast::If).getThen(), to.(Ast::If).getElse()]
  or
  src = [to.(Ast::Unless).getThen(), to.(Ast::Unless).getElse()]
  or
  src = [to.(Ast::Case).getWhens(_).getBody(), to.(Ast::Case).getElse()]
  or
  src = [to.(Ast::Or).getLeft(), to.(Ast::Or).getRight(), to.(Ast::And).getRight()]
  or
  src = [to.(Ast::Cast).getObj(), to.(Ast::NilableCast).getObj()]
  or
  src = to.(Ast::ExceptionHandler).getBody()
  or
  src =
    [
      to.(Ast::ArrayLiteral).getElements(_), to.(Ast::TupleLiteral).getElements(_),
      to.(Ast::HashLiteral).getEntriesValue(_), to.(Ast::NamedTupleLiteral).getEntriesValue(_)
    ]
  or
  // What a call gives back is taken to hold what it was called on and
  // what it was given: `name.strip`, `ARGV[0]`, `File.join(root, name)`.
  // For most calls that is so, and for the rest it is a row to read.
  // A `map` with a block gives back what its block gives, not what it
  // was called on: the receiver reaches the block's parameter instead.
  src = to.(Ast::Call).getObj() and not givesBlockValue(to)
  or
  givesBlockValue(to) and src = bodyValue(to.(Ast::Call).getBlock().getBody())
  or
  src = [to.(Ast::Call).getArgs(_), to.(Ast::Call).getNamedArgs(_).getValue()]
}

/** Holds if the value of `src` reaches `to` in one step. */
predicate localStep(Ast::AstNode src, Ast::AstNode to) {
  assignedThenRead(_, _, src, to) or
  parameterRead(src, to) or
  blockParameter(src, to) or
  betweenMethods(src, to) or
  partOf(src, to)
}

/**
 * Holds if `n` is where a value comes in from outside the program: `what`
 * names where from. Matched by name, as everything here is.
 */
predicate isSource(Ast::AstNode n, string what) {
  pathName(n) = "ARGV" and what = "ARGV"
  or
  pathName(n) = "ENV" and what = "ENV"
  or
  exists(Ast::Call c | c = n |
    not exists(c.getObj()) and c.getName() = ["gets", "read_line"] and what = "STDIN"
    or
    pathName(c.getObj()) = "STDIN" and what = "STDIN"
    or
    c.getName() =
      ["query_params", "form_params", "body", "headers", "cookies", "path", "resource", "query"] and
    isRequest(c.getObj()) and
    what = "HTTP request"
    or
    // `env.params.query`: a part of the request, read from a request context.
    requestParamsPart(c.getName()) and
    isRequestContext(c.getObj().(Ast::Call).getObj()) and
    c.getObj().(Ast::Call).getName() = "params" and
    what = "HTTP request"
    or
    // `OpenQueue.take`: what the operating system handed over to open.
    exists(string type, string method |
      osHandoffCall(type, method) and c.getName() = method and lastName(c.getObj()) = type
    ) and
    what = "OS open request"
    or
    exists(c.getObj()) and
    c.getName() = ["query_one", "query_one?", "query_all", "scalar"] and
    what = "database row"
  )
}

/** Holds if `n` is written as an HTTP request: `request`, `context.request`, `@request`. */
private predicate isRequest(Ast::AstNode n) {
  n.(Ast::Var).getName() = ["request", "req"] or
  n.(Ast::Call).getName() = "request" or
  n.(Ast::InstanceVar).getName() = "@request"
}

/**
 * Holds if `read` reads a request context: the parameter, at a place
 * `requestBlockCall` names, of a block `read` is in, where no block
 * nearer to `read` has a parameter of that name; or a parameter of the
 * method `read` is in that `requestContextParameter` names. Where the
 * variable comes from decides, so a local, an instance variable and the
 * parameter of any other block are none. With no row in the two
 * predicates this holds for nothing.
 */
private predicate isRequestContext(Ast::Var read) {
  exists(Ast::Call route, Ast::Block b, int position |
    requestBlockCall(route.getName(), position) and
    b = route.getBlock() and
    b.getArgs(position).getName() = read.getName() and
    insideBlock(read, b) and
    not exists(Ast::Block nearer |
      insideBlock(nearer, b) and
      insideBlock(read, nearer) and
      nearer.getArgs(_).getName() = read.getName()
    )
  )
  or
  exists(Ast::Def d, Ast::Arg param, string name, string typeEnding |
    requestContextParameter(name, typeEnding) and
    d = enclosingDef(read) and
    param = d.getArgs(_) and
    param.getName() = read.getName() and
    (name = param.getName() or name = "*")
  |
    typeEnding = "-" and not exists(param.getRestriction())
    or
    exists(Ast::Path type, int last |
      type = param.getRestriction() and
      last = max(int i | exists(type.getNames(i))) and
      type.getNames(last).matches("%" + typeEnding)
    )
  )
}

/**
 * Holds if `n` is where a value of someone's choosing does harm of kind
 * `kind` (`shell`, `sql` or `path`). `c` is the call and `how` names it.
 */
predicate isSink(Ast::AstNode n, string kind, Ast::Call c, string how) {
  kind = "shell" and
  exists(string way, string part, string shell |
    shellOut(c, way) and
    n = shellArgument(c, part) and
    (if throughShell(c) then shell = "shell" else shell = "no shell") and
    // Without a shell an argument is handed over as it is, which is the safe way.
    (part = "command" or shell = "shell") and
    how = way + " " + part + ", " + shell
  )
  or
  // A whole argument without a shell is handed over as it is, and can still
  // be read as an option when nothing marks the end of the options.
  kind = "shell" and
  exists(string way | shellOut(c, way) and isOptionPlace(c, n) |
    how = way + " argument, no shell, read as an option"
  )
  or
  kind = "sql" and
  how = c.getName() and
  (
    n = c.getArgs(0) and runsStatement(c)
    or
    sqlStatement(c, n, _)
  )
  or
  kind = "path" and n = joinedPart(c, how) and not isInlineContainedJoin(c)
  or
  kind = "path" and n = wholePath(c, how)
}

/**
 * Holds if a value that passes through `n` can do no harm of kind `kind`
 * after it: a number, a value quoted for the shell, a file name with its
 * directories cut off and literal text on both sides (`isEnclosedBasename`), a hex digest,
 * a local or getter a test guards at this use (`testGuards`), the path a join gives
 * back (reported at the join), or a name quoted for SQL by a call
 * `sqlIdentifierQuote` names.
 */
predicate isBarrier(Ast::AstNode n, string kind) {
  kind = ["shell", "sql", "path"] and
  (givesNumberOrBool(n.(Ast::Call).getName()) or castToNumberOrBool(n))
  or
  // A value read from a constant hash of fixed text that nothing changes.
  kind = ["shell", "sql", "path"] and isFixedHashLookup(n)
  or
  kind = "shell" and isQuoted(n)
  or
  kind = "sql" and isQuotedSqlName(n)
  or
  kind = "sql" and
  exists(Ast::Var v | v = n | listGuards(v, v.getName()))
  or
  kind = "path" and
  (
    isEnclosedBasename(n)
    or
    // A hex digest, or a slice of one, cannot hold "/" or be "..".
    isHexDigest(n)
    or
    // A gsub that keeps only letters, digits, _ and -.
    isSafeNameGsub(n)
    or
    // What a same-file method gives back only after an anchored check of one safe class.
    isCheckedNameCall(n)
    or
    testGuards(n, keyOf(n))
    or
    // What a join gives back: the join is where a part after the first is
    // reported, so the path it makes is not reported again where it is
    // used. A first part goes on through `firstPartOf`, in `flowsTo`.
    exists(joinedPart(n.(Ast::Call), _))
  )
}

/**
 * Holds if `mid` is the first part of the join `n`: `File.join(mid, ...)`,
 * `Path.new(mid, ...)`, `Path[mid, ...]`, `mid / part` on a path, or the
 * array `mid` joined with a slash. A join reports the parts after its
 * first, so a value that comes in as the first part goes on in the path
 * the join makes, to be reported where that path is used.
 */
private predicate firstPartOf(Ast::AstNode mid, Ast::Call n) {
  exists(string how | exists(joinedPart(n, how)) |
    how = ["File.join", "Path.new", "Path[]"] and mid = n.getArgs(0)
    or
    how = ["Path#/", "Array#join"] and mid = n.getObj()
  )
}

/**
 * Holds if `mid` is a part after the first of the array `n` that a join
 * with a slash is called on: reported at the join, so it does not go on
 * into the array.
 */
private predicate laterArrayPart(Ast::AstNode mid, Ast::ArrayLiteral n) {
  exists(Ast::Call c, int i |
    exists(joinedPart(c, "Array#join")) and n = c.getObj() and i > 0 and mid = n.getElements(i)
  )
}

/** Holds if a value from the source `source` reaches `n` and can still do harm of kind `kind`. */
predicate flowsTo(Ast::AstNode source, Ast::AstNode n, string kind) {
  isSource(source, _) and n = source and kind = ["shell", "sql", "path"]
  or
  exists(Ast::AstNode mid |
    flowsTo(source, mid, kind) and
    localStep(mid, n) and
    not isBarrier(n, kind) and
    not (kind = "path" and laterArrayPart(mid, n))
  )
  or
  // The path a join makes stops what came in after the first part, and
  // carries on what came in as the first part.
  kind = "path" and
  exists(Ast::AstNode mid | flowsTo(source, mid, kind) and firstPartOf(mid, n))
}

/** Holds if `n` is on a way from `source` to the sink `sink`. */
private predicate between(Ast::AstNode source, Ast::AstNode n, Ast::AstNode sink, string kind) {
  flowsTo(source, sink, kind) and isSink(sink, kind, _, _) and n = sink
  or
  exists(Ast::AstNode next |
    between(source, next, sink, kind) and
    localStep(n, next) and
    flowsTo(source, n, kind)
  )
}

/**
 * Holds if the statement `w` gives the local `name` a value that a way
 * from `source` to `sink` then reads.
 */
private predicate assignmentBetween(
  Ast::AstNode source, Ast::AstNode sink, string kind, Ast::AstNode w, string name
) {
  exists(Ast::AstNode value, Ast::Var read |
    assignedThenRead(w, name, value, read) and
    between(source, value, sink, kind) and
    between(source, read, sink, kind)
  )
}

/** Gets the number of assignments on the ways from `source` to `sink`. */
int assignmentsBetween(Ast::AstNode source, Ast::AstNode sink, string kind) {
  flowsTo(source, sink, kind) and
  isSink(sink, kind, _, _) and
  result = count(Ast::AstNode w | assignmentBetween(source, sink, kind, w, _))
}

/** Gets the locals on the ways from `source` to `sink`, in the order they are first given a value. */
string localsBetween(Ast::AstNode source, Ast::AstNode sink, string kind) {
  flowsTo(source, sink, kind) and
  isSink(sink, kind, _, _) and
  result =
    concat(string name, int line |
      line =
        min(Ast::AstNode w |
          assignmentBetween(source, sink, kind, w, name)
        |
          w.getLocation().getStartLine()
        )
    |
      name, " > " order by line, name
    )
}
