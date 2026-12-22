/**
 * Where the security queries of ql/src/security look: the calls that
 * start a program, run a statement or name a path, and the argument of
 * each that matters (plan 2459, slices 4 and 6). The syntax queries and
 * the taint query read the same places from here.
 *
 * Syntax only, as SecuritySyntax.qll is: a call is matched by its name and
 * by how its receiver is written.
 */

import Crystal
import SecuritySyntax
import SecurityNames

// Starting a program.
/** Holds if `c` starts a program, and `how` names the way it is written. */
predicate shellOut(Ast::Call c, string how) {
  not exists(c.getObj()) and c.getName() = "`" and how = "backticks"
  or
  not exists(c.getObj()) and c.getName() = "system" and how = "system"
  or
  exists(string name | name = ["run", "new", "exec"] |
    isCallOn(c, "Process", name) and how = "Process." + name
  )
}

/** Holds if `c` hands its command to a shell, as far as the call itself says. */
predicate throughShell(Ast::Call c) {
  c.getName() = ["`", "system"]
  or
  exists(Ast::NamedArgument shell | shell = c.getNamedArgs(_) and shell.getName() = "shell" |
    not exists(Ast::BoolLiteral no | no = shell.getValue() and not no.isValue())
  )
  or
  // The program is a shell and is told to run a command: `Process.run("sh", ["-c", ...])`.
  c.getArgs(0).(Ast::StringLiteral).getValue() =
    ["sh", "bash", "zsh", "dash", "/bin/sh", "/bin/bash"] and
  shellArgument(c, "argument").(Ast::StringLiteral).getValue() = "-c"
}

/**
 * Gets what `c` is given as its command (`part` is "command") or as one of
 * its arguments ("argument"): the expression itself, a string or not.
 */
Ast::AstNode shellArgument(Ast::Call c, string part) {
  part = "command" and
  (
    result = c.getArgs(0)
    or
    exists(Ast::NamedArgument a | a = c.getNamedArgs(_) and a.getName() = "command" |
      result = a.getValue()
    )
  )
  or
  part = "argument" and
  exists(Ast::AstNode list |
    list = c.getArgs(1)
    or
    exists(Ast::NamedArgument a | a = c.getNamedArgs(_) and a.getName() = "args" |
      list = a.getValue()
    )
  |
    result = list or
    result = list.(Ast::ArrayLiteral).getElements(_) or
    result = list.(Ast::TupleLiteral).getElements(_)
  )
}

/** Gets the string with pasted values that is `c`'s command or one of its arguments. */
Ast::StringInterpolation builtString(Ast::Call c, string part) { result = shellArgument(c, part) }

/**
 * Holds if `n` is an argument `c` hands to a program without a shell, in a
 * place where the program can read it as an option: an element of a
 * literal list that is not a string starting with text (a literal has no
 * source, so it needs no case), with no `"--"` before it in the list.
 */
predicate isOptionPlace(Ast::Call c, Ast::AstNode n) {
  shellOut(c, _) and
  not throughShell(c) and
  n = shellArgument(c, "argument") and
  exists(Ast::ArrayLiteral list, int i | n = list.getElements(i) |
    not exists(int j | j < i and list.getElements(j).(Ast::StringLiteral).getValue() = "--")
  ) and
  not exists(n.(Ast::StringInterpolation).getExpressions(0).(Ast::StringLiteral))
}

/** Holds if `e` is `Process.quote(...)` or one of its two variants. */
predicate isQuoted(Ast::AstNode e) {
  isCallOn(e, "Process", ["quote", "quote_posix", "quote_windows"])
}

// Running a statement.
/** Holds if `name` is a method of crystal-db that takes the statement first. */
predicate isDbMethod(string name) {
  name =
    [
      "exec", "query", "query_one", "query_one?", "query_all", "query_each", "scalar", "prepare",
      "fetch_or_build_prepared_statement"
    ]
}

/**
 * Holds if `c` runs a statement it is handed: a method `isDbMethod` names,
 * called on something that is not itself a statement made by `prepare` or
 * `build`. The arguments of a call on such a statement are values bound to
 * it, not its text. `build` is not in `isDbMethod`: the name is common
 * outside crystal-db, so a statement `build` makes is not read.
 */
predicate runsStatement(Ast::Call c) {
  exists(c.getObj()) and
  isDbMethod(c.getName()) and
  not c.getObj().(Ast::Call).getName() = ["prepare", "build"]
}

/** Gets the text `s` starts with, when it starts with text. */
string firstText(Ast::StringInterpolation s) {
  result = s.getExpressions(0).(Ast::StringLiteral).getValue()
}

/** Holds if `s` starts with an SQL keyword in capitals, after any white space. */
predicate startsLikeSql(Ast::StringInterpolation s) {
  firstText(s)
      .regexpMatch("(?s)\\s*(SELECT|INSERT|UPDATE|DELETE|REPLACE|CREATE|DROP|ALTER|PRAGMA|WITH|ATTACH|DETACH|VACUUM|ANALYZE|REINDEX|SAVEPOINT|RELEASE|ROLLBACK|BEGIN|EXPLAIN)\\b.*")
}

/** Gets a string handed to `c`, as a positional or a named argument. */
Ast::StringInterpolation stringArgument(Ast::Call c) {
  result = c.getArgs(_) or result = c.getNamedArgs(_).getValue()
}

/**
 * Holds if `sql` is a statement handed to `c` with values pasted in: `why`
 * says whether the method's name, the text's first word, or both say so.
 */
predicate sqlStatement(Ast::Call c, Ast::StringInterpolation sql, string why) {
  sql = c.getArgs(0) and
  runsStatement(c) and
  (if startsLikeSql(sql) then why = "db method, SQL text" else why = "db method")
  or
  sql = stringArgument(c) and
  startsLikeSql(sql) and
  not (sql = c.getArgs(0) and runsStatement(c)) and
  why = "SQL text"
}

// Naming a path.
/**
 * Gets an argument of the `File`, `Dir` or `FileUtils` call `c` that names a
 * path: the first, and the second as well where the method takes two paths.
 * What `File.write` is given to write is not one.
 */
Ast::AstNode pathArgument(Ast::Call c) {
  result = c.getArgs(0)
  or
  c.getName() = ["rename", "copy", "link", "symlink", "cp", "cp_r", "mv", "ln", "ln_s", "same?"] and
  result = c.getArgs(1)
}

/** Holds if `n` is a path written with `Path[...]` or `Path.new(...)`, or `/` on one. */
private predicate isPathValue(Ast::AstNode n) {
  isCallOn(n.(Ast::Call), "Path", ["[]", "new"])
  or
  n.(Ast::Call).getName() = "/" and isPathValue(n.(Ast::Call).getObj())
}

/**
 * Gets a part of a path that `c` joins after the first part: `how` names
 * the way the path is written.
 */
Ast::AstNode joinedPart(Ast::Call c, string how) {
  exists(int i | i > 0 |
    isCallOn(c, "File", "join") and how = "File.join" and result = c.getArgs(i)
    or
    isCallOn(c, "Path", "new") and how = "Path.new" and result = c.getArgs(i)
    or
    isCallOn(c, "Path", "[]") and how = "Path[]" and result = c.getArgs(i)
    or
    // `[root, name].join("/")`: an array literal joined with a slash.
    c.getName() = "join" and
    c.getArgs(0).(Ast::StringLiteral).getValue() = "/" and
    how = "Array#join" and
    result = c.getObj().(Ast::ArrayLiteral).getElements(i)
  )
  or
  // `Path[root] / name`: the part after `/` on a path.
  c.getName() = "/" and
  isPathValue(c.getObj()) and
  how = "Path#/" and
  result = c.getArgs(0)
  or
  exists(Ast::StringInterpolation s, int i |
    pathName(c.getObj()) = ["File", "Dir", "FileUtils"] and
    how = pathName(c.getObj()) + "." + c.getName() + " with a pasted path" and
    s = pathArgument(c) and
    s.getExpressions(_).(Ast::StringLiteral).getValue().matches("%/%") and
    i > 0 and
    result = s.getExpressions(i)
  )
}

/**
 * Gets a path argument of the `File`, `Dir` or `FileUtils` call `c` that is
 * a whole path, not a string with values pasted into it (`joinedPart` reads
 * those): `how` names the call. A program opens whole paths of its own all
 * the time, so this is a sink only for a value from a source (LocalFlow),
 * never for the syntax queries. A value pasted first into a path string
 * (`"#{dir}/settings.json"`) is where that path starts, and is one too.
 */
Ast::AstNode wholePath(Ast::Call c, string how) {
  pathName(c.getObj()) = ["File", "Dir", "FileUtils"] and
  c.getName() =
    [
      "open", "new", "read", "read_lines", "each_line", "write", "append", "delete", "rename",
      "copy", "link", "symlink", "children", "entries", "mkdir", "mkdir_p", "rm", "rm_r", "rm_rf",
      "cp", "cp_r", "mv"
    ] and
  exists(Ast::AstNode arg | arg = pathArgument(c) |
    result = arg and
    not result instanceof Ast::StringInterpolation and
    how = pathName(c.getObj()) + "." + c.getName() + " with a whole path"
    or
    result = arg.(Ast::StringInterpolation).getExpressions(0) and
    not result instanceof Ast::StringLiteral and
    how = pathName(c.getObj()) + "." + c.getName() + " with a pasted first part"
  )
}

/** Gets a value inside the joined part `part`: the part, or what is pasted into it. */
Ast::AstNode valueIn(Ast::AstNode part) {
  not part instanceof Ast::StringInterpolation and result = part
  or
  result = pastedAt(part, _)
}

/** Holds if `v` is written in a way this query takes as safe, or cannot follow. */
predicate isPassedOver(Ast::AstNode v) {
  v instanceof Ast::StringLiteral or
  isFixedValue(v) or
  v instanceof Ast::Path or
  v instanceof Ast::InstanceVar or
  v instanceof Ast::ClassVar or
  isEnclosedBasename(v) or
  isHexDigest(v) or
  isHexDigestLocal(v) or
  isProcessOrRandomName(v) or
  isFixedText(v) or
  isHexDigestCall(v) or
  isCheckedNameLocal(v) or
  isSafeNameGsub(v) or
  isSafeNameGsubLocal(v) or
  isDirectoryEntryName(v) or
  isCheckedComponent(v) or
  isOneComponentPiece(v)
}

// A name that cannot hold "/", pasted before fixed text (plan 2542, R4).
/**
 * Holds if `c` is `x.gsub(/[^C]/, R)` or `x.gsub(/[^C]+/, R)` where the
 * class `C` names only letters, digits, `_`, `-` and `.` (one by one or as
 * ranges) and `R` is a string literal without `/`: a `/` is always
 * replaced. Unlike `isSafeNameGsub`, `.` may be kept.
 */
private predicate isSlashFreeGsub(Ast::Call c) {
  c.getName() = "gsub" and
  not exists(c.getArgs(2)) and
  not exists(c.getBlock()) and
  c.getArgs(0)
      .(Ast::RegexLiteral)
      .getValue()
      .(Ast::StringLiteral)
      .getValue()
      .regexpMatch("\\[\\^[A-Za-z0-9_.-]+\\]\\+?") and
  not c.getArgs(1).(Ast::StringLiteral).getValue().matches("%/%")
}

/**
 * Holds if `n` cannot hold a `/`: a string literal without one, a number,
 * `isSlashFreeGsub`, a slice `[...]` of such a value, or a local, not a
 * parameter, every write of which in its method is one of those or a
 * slice of the local itself.
 */
private predicate isSlashFree(Ast::AstNode n) {
  n instanceof Ast::StringLiteral and
  not n.(Ast::StringLiteral).getValue().matches("%/%")
  or
  isNumber(n)
  or
  isSlashFreeGsub(n)
  or
  exists(Ast::Call c | c = n | c.getName() = "[]" and isSlashFree(c.getObj()))
  or
  exists(Ast::Var v, Ast::Def d | v = n and d = enclosingDef(v) |
    not d.getArgs(_).getName() = v.getName() and
    slashFreeWritesFrom(d, v.getName(), 0)
  )
}

/**
 * Holds if every write of the local `name` in `d` from the `i`th on keeps
 * it free of `/`: its value is `isSlashFree`, or a slice `[...]` of the
 * local itself.
 */
private predicate slashFreeWritesFrom(Ast::Def d, string name, int i) {
  exists(localWriteValue(d, name, _)) and
  i = count(int j | exists(localWriteValue(d, name, j)))
  or
  exists(Ast::AstNode w | w = localWriteValue(d, name, i) |
    isSlashFree(w)
    or
    w.(Ast::Call).getName() = "[]" and w.(Ast::Call).getObj().(Ast::Var).getName() = name
  ) and
  slashFreeWritesFrom(d, name, i + 1)
}

/**
 * Holds if `v` is pasted into a string every pasted piece of which is
 * `isSlashFree`, whose literal pieces hold no `/`, and which ends in a
 * literal with a character other than `.`: the string is one path
 * component, never empty, `.` or `..`, as `"#{host}.burl"`.
 */
private predicate isOneComponentPiece(Ast::AstNode v) {
  exists(Ast::StringInterpolation s, int last |
    v = s.getExpressions(_) and
    not v instanceof Ast::StringLiteral and
    last = max(int i | exists(s.getExpressions(i))) and
    s.getExpressions(last).(Ast::StringLiteral).getValue().regexpMatch(".*[^.].*") and
    forall(Ast::AstNode p | p = s.getExpressions(_) |
      p.(Ast::StringLiteral).getValue().regexpMatch("[^/]*")
      or
      not p instanceof Ast::StringLiteral and isSlashFree(p)
    )
  )
}

// A join after a listed check that raises (plan 2542, R3).
/**
 * Holds if `c` calls, with one argument and no block, a method that
 * `pathComponentCheck` lists on the type `c` is called on, and whose name
 * ends in `!`: a method that answers with a Bool is not taken.
 */
private predicate isComponentCheckCall(Ast::Call c) {
  exists(string type |
    pathComponentCheck(type, c.getName()) and
    c.getName().matches("%!") and
    lastName(c.getObj()) = type and
    exists(c.getArgs(0)) and
    not exists(c.getArgs(1)) and
    not exists(c.getBlock())
  )
}

/**
 * Holds if `e` reads the local `local` (and `m` is `""`), or calls the
 * method `m` on it with no argument and no block, as `attachment.filename`.
 */
private predicate readsOnLocal(Ast::AstNode e, string local, string m) {
  e.(Ast::Var).getName() = local and m = ""
  or
  exists(Ast::Call c | c = e |
    c.getObj().(Ast::Var).getName() = local and
    m = c.getName() and
    not exists(c.getArgs(_)) and
    not exists(c.getBlock())
  )
}

/** Holds if statement `k` of `body` assigns the local `local`, anywhere inside it. */
private predicate assignsLocalAt(Ast::Expressions body, int k, string local) {
  exists(Ast::AstNode a | a = body.getExpressions(k).getAChild*() |
    a.(Ast::Assign).getTarget().(Ast::Var).getName() = local or
    a.(Ast::OpAssign).getTarget().(Ast::Var).getName() = local
  )
}

/**
 * Holds if `v` reads, in statement `j` of a def's body, what statement `i`
 * of that body, `i` before `j`, gave to `isComponentCheckCall` on its own:
 * not inside a branch, a `begin`/`rescue` or a block. No statement from
 * the check to the one holding `v` assigns the local, and no block around
 * `v` names its own parameter as the local.
 */
predicate isCheckedComponent(Ast::AstNode v) {
  exists(Ast::Expressions body, Ast::Call check, int i, int j, string local, string m |
    body = any(Ast::Def d).getBody() and
    check = body.getExpressions(i) and
    isComponentCheckCall(check) and
    readsOnLocal(check.getArgs(0), local, m) and
    v = body.getExpressions(j).getAChild+() and
    j > i and
    readsOnLocal(v, local, m) and
    not exists(int k | k in [i + 1 .. j] | assignsLocalAt(body, k, local)) and
    not exists(Ast::Block b | b = body.getExpressions(j).getAChild*() and v = b.getAChild+() |
      b.getArgs(_).getName() = local
    )
  )
}

/**
 * Holds if `n` is a `basename` call pasted into a string with literal
 * text right beside it, on at least one side, that does not end (before)
 * or start (after) with `/`: `"#{File.basename(p)}.lock"`. The basename is
 * then part of a longer name, never a whole `..`, `.` or empty one. A
 * basename by itself can be any of those (the basename of `a/..` is `..`),
 * and so can one with only `/` beside it: `"a/#{File.basename(p)}/b"`.
 */
predicate isEnclosedBasename(Ast::AstNode n) {
  n.(Ast::Call).getName() = "basename" and
  exists(Ast::StringInterpolation s, int i | s.getExpressions(i) = n |
    s.getExpressions(i - 1).(Ast::StringLiteral).getValue().regexpMatch("(?s).*[^/]")
    or
    s.getExpressions(i + 1).(Ast::StringLiteral).getValue().regexpMatch("(?s)[^/].*")
  )
}

/**
 * Holds if `n` is the process id or random text from `Random::Secure`
 * that holds only letters, digits, `-`, `_` and `=`: `Process.pid`,
 * `Random::Secure.hex(...)` or `Random::Secure.urlsafe_base64(...)`.
 * It can never hold a `/` or be `..`. `Random::Secure.base64` can hold a
 * `/`, so it is not one.
 */
predicate isProcessOrRandomName(Ast::AstNode n) {
  isCallOn(n, "Process", "pid")
  or
  isCallOn(n, "Random::Secure", ["hex", "urlsafe_base64"])
}

/** Holds if `n` is a hex digest, whose text is only `0-9a-f`: `hexdigest(...)`, or a slice of one (`[0, 32]`). */
predicate isHexDigest(Ast::AstNode n) {
  n.(Ast::Call).getName() = "hexdigest"
  or
  exists(Ast::Call slice | slice = n | slice.getName() = "[]" and isHexDigest(slice.getObj()))
}

/** Holds if `v` is a local, not a parameter, that its method assigns only hex digests, at least once, and never changes with an operator. */
predicate isHexDigestLocal(Ast::Var v) {
  exists(Ast::Def d, string name | d = enclosingDef(v) and name = v.getName() |
    not d.getArgs(_).getName() = name and
    exists(Ast::Assign a | a.getTarget().(Ast::Var).getName() = name and enclosingDef(a) = d) and
    forall(Ast::Assign a | a.getTarget().(Ast::Var).getName() = name and enclosingDef(a) = d |
      isHexDigest(a.getValue())
    ) and
    not exists(Ast::OpAssign o | o.getTarget().(Ast::Var).getName() = name and enclosingDef(o) = d)
  )
}

// Names that cannot climb out of their directory (plan 2542, N7).
/**
 * Holds if `c` calls, with no receiver or on `self`, a method of the same
 * file every def of which in the database gives back only a hex digest
 * (`isHexDigest`), at its end and at every `return`.
 */
predicate isHexDigestCall(Ast::Call c) {
  isOwnCall(c) and
  exists(Ast::Def d |
    d.getName() = c.getName() and d.getLocation().getFile() = c.getLocation().getFile()
  ) and
  forall(Ast::Def d | d.getName() = c.getName() |
    exists(defGives(d)) and
    forall(Ast::AstNode v | v = defGives(d) | isHexDigest(v))
  )
}

/**
 * Holds if `d` takes one parameter, first raises unless the parameter
 * matches an anchored regex of one class of letters, digits, `_` and `-`
 * repeated (`/\A[0-9a-f]{32}\z/`), and then gives the parameter back. What
 * such a method gives back holds no `/` and no `.`. In the class, `-` is
 * read only as a range between two lowercase letters, two capitals or two
 * digits, or as the last character: `[--9]` runs from `-` to `9` and holds
 * `.` and `/`.
 */
private predicate isCheckedNameDef(Ast::Def d) {
  exists(string p, Ast::Unless check, Ast::Call test |
    p = d.getArgs(0).getName() and
    not exists(d.getArgs(1)) and
    check = d.getBody().(Ast::Expressions).getExpressions(0) and
    test = check.getCond() and
    test.getName() = "matches?" and
    test.getObj().(Ast::Var).getName() = p and
    test.getArgs(0)
        .(Ast::RegexLiteral)
        .getValue()
        .(Ast::StringLiteral)
        .getValue()
        .regexpMatch("\\\\A\\[([A-Za-z0-9_]|[a-z]-[a-z]|[A-Z]-[A-Z]|[0-9]-[0-9])+-?\\](\\{[0-9]+(,[0-9]*)?\\}|\\+)\\\\z") and
    branchStops(check.getThen()) and
    bodyValue(d.getBody()).(Ast::Var).getName() = p
  )
}

/**
 * Holds if `c` calls a method that has a def in the file of `c`, and every
 * def of that name is `isCheckedNameDef`. Matched by name, as the rest of
 * this file matches methods.
 */
predicate isCheckedNameCall(Ast::Call c) {
  exists(Ast::Def d |
    d.getName() = c.getName() and d.getLocation().getFile() = c.getLocation().getFile()
  ) and
  forall(Ast::Def d | d.getName() = c.getName() | isCheckedNameDef(d))
}

/** Holds if `v` is a local, not a parameter, that its method sets only with `=` and only to an `isCheckedNameCall`. */
predicate isCheckedNameLocal(Ast::Var v) {
  exists(Ast::Def d, string name | d = enclosingDef(v) and name = v.getName() |
    not d.getArgs(_).getName() = name and
    exists(Ast::Assign a | a.getTarget().(Ast::Var).getName() = name and enclosingDef(a) = d) and
    forall(Ast::Assign a | a.getTarget().(Ast::Var).getName() = name and enclosingDef(a) = d |
      isCheckedNameCall(a.getValue())
    ) and
    not exists(Ast::OpAssign o | o.getTarget().(Ast::Var).getName() = name and enclosingDef(o) = d)
  )
}

/**
 * Holds if `c` is `x.gsub(/[^C]/, R)` or `x.gsub(/[^C]+/, R)` where the
 * class `C` names only letters, digits, `_` and `-` (one by one or as
 * ranges such as `A-Z`) and `R` is a string literal of those characters:
 * what is left holds no `/` and no `.`, so it can never climb.
 */
predicate isSafeNameGsub(Ast::Call c) {
  c.getName() = "gsub" and
  not exists(c.getArgs(2)) and
  not exists(c.getBlock()) and
  c.getArgs(0)
      .(Ast::RegexLiteral)
      .getValue()
      .(Ast::StringLiteral)
      .getValue()
      .regexpMatch("\\[\\^[A-Za-z0-9_-]+\\]\\+?") and
  c.getArgs(1).(Ast::StringLiteral).getValue().regexpMatch("[A-Za-z0-9_-]*")
}

/**
 * Holds if `v` is a local, not a parameter, that its method sets only with
 * `=` and only to a `gsub` `isSafeNameGsub` takes.
 */
predicate isSafeNameGsubLocal(Ast::Var v) {
  exists(Ast::Def d, string name | d = enclosingDef(v) and name = v.getName() |
    not d.getArgs(_).getName() = name and
    exists(Ast::Assign a | a.getTarget().(Ast::Var).getName() = name and enclosingDef(a) = d) and
    forall(Ast::Assign a | a.getTarget().(Ast::Var).getName() = name and enclosingDef(a) = d |
      isSafeNameGsub(a.getValue())
    ) and
    not exists(Ast::OpAssign o | o.getTarget().(Ast::Var).getName() = name and enclosingDef(o) = d)
  )
}

/**
 * Holds if `list` is `Dir.children(d)`, then any number of times sorted
 * (`sort` or `sort!` with no argument and no block) or filtered (`select`,
 * `select!`, `reject` or `reject!` with a block and no argument): each
 * keeps only names the directory gave (plan 2542, R2).
 */
private predicate isDirectoryNameList(Ast::Call list) {
  isCallOn(list, "Dir", "children")
  or
  isDirectoryNameList(list.getObj()) and
  not exists(list.getArgs(_)) and
  (
    list.getName() = ["sort", "sort!"] and not exists(list.getBlock())
    or
    list.getName() = ["select", "select!", "reject", "reject!"] and exists(list.getBlock())
  )
}

/**
 * Holds if `c` lists a directory's entries one name at a time:
 * `Dir.each_child(d)`, or `each`, `map`, `compact_map`, `flat_map`,
 * `select` or `reject` on `isDirectoryNameList`.
 */
private predicate listsDirectoryNames(Ast::Call c) {
  isCallOn(c, "Dir", "each_child")
  or
  c.getName() = ["each", "map", "compact_map", "flat_map", "select", "reject"] and
  isDirectoryNameList(c.getObj())
}

/**
 * Holds if `v` reads the one parameter of a block given to
 * `listsDirectoryNames`, which nothing in the block gives another value:
 * a name from a directory listing, which never holds a `/` and is never
 * `.` or `..`.
 */
predicate isDirectoryEntryName(Ast::Var v) {
  exists(Ast::Call c, Ast::Block b, string name |
    listsDirectoryNames(c) and
    b = c.getBlock() and
    name = b.getArgs(0).getName() and
    not exists(b.getArgs(1)) and
    v.getName() = name and
    v = b.getAChild+() and
    not exists(Ast::Block inner | inner = b.getAChild+() and v = inner.getAChild+() |
      inner.getArgs(_).getName() = name
    ) and
    not exists(Ast::Assign a | a = b.getAChild+() | a.getTarget().(Ast::Var).getName() = name) and
    not exists(Ast::OpAssign a | a = b.getAChild+() | a.getTarget().(Ast::Var).getName() = name)
  )
}

// A join checked to stay under its root (plan 2542, N8).
/** Gets the name of `e` when it is a local or an instance variable (`@root`). */
private string variableName(Ast::AstNode e) {
  result = e.(Ast::Var).getName() or result = e.(Ast::InstanceVar).getName()
}

/**
 * Holds if `e` is `"#{root}/"`: the variable `root` (a local or an instance
 * variable) and then exactly `/`, and nothing else.
 */
private predicate isRootWithSlash(Ast::AstNode e, string root) {
  exists(Ast::StringInterpolation s | s = e |
    variableName(s.getExpressions(0)) = root and
    s.getExpressions(1).(Ast::StringLiteral).getValue() = "/" and
    not exists(s.getExpressions(2))
  )
}

/** Holds if `test` is `x.starts_with?("#{root}/")`, or `!` of that when `negated` is true. */
private predicate isUnderRootTest(Ast::AstNode test, string x, string root, boolean negated) {
  exists(Ast::Call c | c = test |
    c.getName() = "starts_with?" and
    c.getObj().(Ast::Var).getName() = x and
    isRootWithSlash(c.getArgs(0), root) and
    not exists(c.getArgs(1)) and
    negated = false
  )
  or
  exists(Ast::Not not_ | not_ = test |
    isUnderRootTest(not_.getExp(), x, root, false) and negated = true
  )
}

/** Holds if statement `i` of `d`'s body is `x = File.expand_path(path)`, with one argument. */
pragma[nomagic]
private predicate expandsInto(Ast::Def d, int i, string x, string path) {
  exists(Ast::Assign a, Ast::Call e |
    a = d.getBody().(Ast::Expressions).getExpressions(i) and
    e = a.getValue() and
    isCallOn(e, "File", "expand_path") and
    path = e.getArgs(0).(Ast::Var).getName() and
    not exists(e.getArgs(1)) and
    x = a.getTarget().(Ast::Var).getName()
  )
}

/** Holds if statement `j` of `d`'s body raises unless `x` starts with `"#{root}/"`. */
pragma[nomagic]
private predicate raisesUnlessUnder(Ast::Def d, int j, string x, string root) {
  exists(Ast::AstNode check | check = d.getBody().(Ast::Expressions).getExpressions(j) |
    isUnderRootTest(check.(Ast::Unless).getCond(), x, root, false) and
    bodyValue(check.(Ast::Unless).getThen()).(Ast::Call).getName() = "raise"
    or
    isUnderRootTest(check.(Ast::If).getCond(), x, root, true) and
    bodyValue(check.(Ast::If).getThen()).(Ast::Call).getName() = "raise"
  )
}

/**
 * Holds if the local `x` is read in `d` after statement `i` of its body
 * ends and before statement `j` starts: the path is used before its check.
 */
pragma[nomagic]
private predicate readBetween(Ast::Def d, int i, int j, string x) {
  exists(Ast::Expressions b, Ast::Var r |
    b = d.getBody() and
    r.getName() = x and
    enclosingDef(r) = d and
    endsBefore(b.getExpressions(i), r) and
    endsBefore(r, b.getExpressions(j))
  )
}

/** Holds if `d` gives the local `name` a value more than once, or with an operator, or at all when `once` is false. */
bindingset[d, name]
private predicate setsMoreThan(Ast::Def d, string name, boolean once) {
  once = true and
  count(Ast::Assign b | b.getTarget().(Ast::Var).getName() = name and enclosingDef(b) = d) > 1
  or
  once = false and
  exists(Ast::Assign b | b.getTarget().(Ast::Var).getName() = name and enclosingDef(b) = d)
  or
  once = [true, false] and
  exists(Ast::OpAssign o | o.getTarget().(Ast::Var).getName() = name and enclosingDef(o) = d)
}

private predicate isContainmentDef(Ast::Def d, int p, int r) {
  exists(string path, string root, string x, int i, int j |
    expandsInto(d, i, x, path) and
    raisesUnlessUnder(d, j, x, root) and
    j > i and
    not readBetween(d, i, j, x) and
    bodyValue(d.getBody()).(Ast::Var).getName() = x and
    path = d.getArgs(p).getName() and
    root = d.getArgs(r).getName() and
    p != r and
    not setsMoreThan(d, x, true) and
    not setsMoreThan(d, root, false)
  )
}

/**
 * Holds if the join `c` is passed straight to a containment check: as the
 * place `p` argument of a call, with no receiver or on `self`, to a
 * method every def of which is `isContainmentDef` with the same places,
 * and the root given there is not the empty string literal. A root that
 * is empty at run time is not seen.
 */
predicate isContainmentGuardedJoin(Ast::Call c) {
  exists(Ast::Call g, int p, int r |
    c = g.getArgs(p) and
    isOwnCall(g) and
    exists(Ast::Def d | d.getName() = g.getName()) and
    forall(Ast::Def d | d.getName() = g.getName() | isContainmentDef(d, p, r)) and
    exists(Ast::AstNode root |
      root = g.getArgs(r)
      or
      not exists(g.getArgs(r)) and
      exists(Ast::Def d | d.getName() = g.getName() | root = d.getArgs(r).getDefaultValue())
    |
      not root.(Ast::StringLiteral).getValue() = ""
    )
  )
}

/**
 * Holds if the join `c` is checked in place to stay under its root:
 * statement `i` of a method is `x = File.expand_path(c)`, `c` is
 * `File.join(root, ...)` with `root` a local or an instance variable, and a
 * later statement raises unless `x` starts with `"#{root}/"`, with no read
 * of `x` between the two (`readBetween`). N8's limits
 * hold: links are not resolved, and a root that is empty or relative at
 * run time is not seen.
 */
predicate isInlineContainedJoin(Ast::Call c) {
  exists(Ast::Def d, int i, int check, string x, string root, Ast::Assign a, Ast::Call e |
    a = d.getBody().(Ast::Expressions).getExpressions(i) and
    e = a.getValue() and
    isCallOn(e, "File", "expand_path") and
    c = e.getArgs(0) and
    not exists(e.getArgs(1)) and
    isCallOn(c, "File", "join") and
    root = variableName(c.getArgs(0)) and
    x = a.getTarget().(Ast::Var).getName() and
    raisesUnlessUnder(d, check, x, root) and
    not readBetween(d, i, check, x) and
    not setsMoreThan(d, x, true)
  )
}

/** Holds if `name` is a method this query counts as a test of a path part. */
predicate isTestName(string name) {
  name =
    [
      "starts_with?", "ends_with?", "includes?", "matches?", "=~", "!~", "in?", "valid?",
      "each_part", "parts", "absolute?", "relative?"
    ]
}

/**
 * Gets the name a test and a later read of `n` share: a local's name, or
 * `x.m` for a call of `m` with no arguments and no block on the local `x`
 * (a getter such as `record.label`). A getter whose value changes between
 * the test and the read is not seen.
 */
string keyOf(Ast::AstNode n) {
  result = n.(Ast::Var).getName()
  or
  exists(Ast::Call c | c = n |
    not exists(c.getArgs(0)) and
    not exists(c.getBlock()) and
    result = c.getObj().(Ast::Var).getName() + "." + c.getName()
  )
}

/**
 * Gets a test of what `keyOf` names `name`: a call `isTestName` names, on it
 * or with it as an argument. A test of how the value begins or ends
 * against fixed text is none (`isEdgeTestOfFixedText`).
 */
private Ast::Call testOf(string name) {
  isTestName(result.getName()) and
  exists(Ast::AstNode v | keyOf(v) = name | v = result.getObj() or v = result.getArgs(_)) and
  not isEdgeTestOfFixedText(result)
}

/** Gets the condition of `g`, an `if` or an `unless`, the modifier forms and `?:` included. */
private Ast::AstNode conditionOf(Ast::AstNode g) {
  result = g.(Ast::If).getCond() or result = g.(Ast::Unless).getCond()
}

/** Gets a branch of `g`, an `if` or an `unless`. */
private Ast::AstNode branchOf(Ast::AstNode g) {
  result = [g.(Ast::If).getThen(), g.(Ast::If).getElse()] or
  result = [g.(Ast::Unless).getThen(), g.(Ast::Unless).getElse()]
}

/** Holds if the branch `b` is, or holds as a statement, a `raise`, `return`, `next` or `break`. */
private predicate branchStops(Ast::AstNode b) {
  exists(Ast::AstNode s | s = b or s = b.(Ast::Expressions).getExpressions(_) |
    s.(Ast::Call).getName() = "raise" and not exists(s.(Ast::Call).getObj())
    or
    s instanceof Ast::Return
    or
    s instanceof Ast::Next
    or
    s instanceof Ast::Break
  )
}

/**
 * Holds if `a` and `b` are in the same method, or both outside any method,
 * as in a script. That they are in one file is left to `endsBefore` and
 * to a branch holding the use. `a` is bound where it is read, and `b`
 * is found from it: as a relation of its own, the second arm would pair
 * every node outside a method with every other.
 */
bindingset[a]
private predicate sameScope(Ast::AstNode a, Ast::AstNode b) {
  enclosingDef(a) = enclosingDef(b)
  or
  not exists(enclosingDef(a)) and
  not exists(enclosingDef(b))
}

/** Holds if `a` ends before `b` starts, in the same file. Both are bound where it is read. */
bindingset[a, b]
private predicate endsBefore(Ast::AstNode a, Ast::AstNode b) {
  exists(Location la, Location lb |
    la = a.getLocation() and lb = b.getLocation() and la.getFile() = lb.getFile()
  |
    la.getEndLine() < lb.getStartLine()
    or
    la.getEndLine() = lb.getStartLine() and la.getEndColumn() < lb.getStartColumn()
  )
}

/**
 * Holds if `s` is a statement after `g` in the list of statements `g` is
 * one of: what runs after `g` whenever `g` does.
 */
pragma[nomagic]
private predicate laterStatement(Ast::AstNode g, Ast::AstNode s) {
  exists(conditionOf(g)) and
  exists(Ast::Expressions list, int i, int j |
    list.getExpressions(i) = g and list.getExpressions(j) = s and j > i
  )
}

/** Gets the local a key of `keyOf` reads: `record` for `record.label`. */
bindingset[key]
private string localOfKey(string key) { result = key.regexpCapture("([^.]+)(\\..*)?", 1) }

/**
 * Holds if `test`, of the key `name` (`keyOf`), guards `use`, where
 * `sameScope` lets it: an `if` or `unless` whose condition holds the test
 * and one of whose branches raises, returns, nexts or breaks, with `use`
 * in a later statement of the list that `if` is a statement of; or `use`
 * is inside a branch of an `if` or `unless` whose condition holds the
 * test. In both, the local the key reads is not changed between the test
 * and the use (`changedBetween`). A check inside a branch that may not
 * run guards nothing after that branch, a test whose answer only picks
 * other work guards nothing, and neither does one that comes after the
 * use. Which way the test points is not read: a branch that stops counts
 * whichever answer it stops on, and a use in the other branch of its own
 * test counts as checked.
 */
bindingset[name]
private predicate guards(Ast::Call test, Ast::AstNode use, string name) {
  exists(Ast::AstNode g |
    test = conditionOf(g).getAChild*() and
    sameScope(g, use)
  |
    branchStops(branchOf(g)) and
    endsBefore(g, use) and
    exists(Ast::AstNode later | laterStatement(g, later) and use = later.getAChild*())
    or
    use = branchOf(g).getAChild*()
  ) and
  not changedBetween(test, localOfKey(name), use)
}

/** Holds if a test of the variable `name` (`isTestName`) guards `use`, as `guards` reads it. */
predicate testGuards(Ast::AstNode use, string name) { guards(testOf(name), use, name) }

/**
 * Gets a test that the variable `name` is in a constant list:
 * `LIST.includes?(name)` or `name.in?(LIST)`, `LIST` a constant. What the
 * constant holds is not read, and a constant a call changes is not seen.
 */
private Ast::Call listTestOf(string name) {
  result.getName() = "includes?" and
  result.getObj() instanceof Ast::Path and
  result.getArgs(0).(Ast::Var).getName() = name
  or
  result.getName() = "in?" and
  result.getObj().(Ast::Var).getName() = name and
  result.getArgs(0) instanceof Ast::Path
}

/** Holds if a test that the variable `name` is in a constant list guards `use`, as `guards` reads it. */
predicate listGuards(Ast::AstNode use, string name) { guards(listTestOf(name), use, name) }

/** Holds if `n` is a call that quotes an SQL name (see `sqlIdentifierQuote`), or a local that holds only one. */
predicate isQuotedSqlName(Ast::AstNode n) {
  isQuotingCall(n)
  or
  isQuotedSqlNameLocal(n)
}

/** Holds if `n` is a call that quotes an SQL name: see `sqlIdentifierQuote`. */
private predicate isQuotingCall(Ast::AstNode n) { sqlIdentifierQuote(n.(Ast::Call).getName()) }

/**
 * Holds if `v` reads a local, not a parameter, that its method assigns at
 * least once and only ever a quoting call (plan 2542, N5): never with an
 * operator assignment, a multiple assignment or `<<`, and with no block
 * parameter of its name.
 */
private predicate isQuotedSqlNameLocal(Ast::Var v) {
  exists(Ast::Def d, string name | d = enclosingDef(v) and name = v.getName() |
    not d.getArgs(_).getName() = name and
    exists(Ast::Assign a | a.getTarget().(Ast::Var).getName() = name and enclosingDef(a) = d) and
    forall(Ast::Assign a | a.getTarget().(Ast::Var).getName() = name and enclosingDef(a) = d |
      isQuotingCall(a.getValue())
    ) and
    not exists(Ast::OpAssign o | o.getTarget().(Ast::Var).getName() = name and enclosingDef(o) = d) and
    not exists(Ast::MultiAssign m |
      m.getTargets(_).(Ast::Var).getName() = name and enclosingDef(m) = d
    ) and
    not exists(Ast::Call c |
      c.getName() = "<<" and c.getObj().(Ast::Var).getName() = name and enclosingDef(c) = d
    ) and
    not exists(Ast::Block b | b.getArgs(_).getName() = name and enclosingDef(b) = d)
  )
}
