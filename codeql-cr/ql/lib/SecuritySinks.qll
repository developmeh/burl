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
      "build", "fetch_or_build_prepared_statement"
    ]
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
  exists(c.getObj()) and
  isDbMethod(c.getName()) and
  (if startsLikeSql(sql) then why = "db method, SQL text" else why = "db method")
  or
  sql = stringArgument(c) and
  startsLikeSql(sql) and
  not (sql = c.getArgs(0) and exists(c.getObj()) and isDbMethod(c.getName())) and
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
  )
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
  isFixedText(v)
}

/**
 * Holds if `n` is a `basename` call pasted into a string with literal
 * text right before and right after it: `".#{File.basename(p)}.lock"`.
 * The part it makes can then never be `..`, `.` or empty. A basename by
 * itself can: the basename of `a/..` is `..`.
 */
predicate isEnclosedBasename(Ast::AstNode n) {
  n.(Ast::Call).getName() = "basename" and
  exists(Ast::StringInterpolation s, int i | s.getExpressions(i) = n |
    s.getExpressions(i - 1).(Ast::StringLiteral).getValue() != "" and
    s.getExpressions(i + 1).(Ast::StringLiteral).getValue() != ""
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

/** Holds if `name` is a method this query counts as a test of a path part. */
predicate isTestName(string name) {
  name =
    [
      "starts_with?", "ends_with?", "includes?", "matches?", "=~", "!~", "in?", "valid?",
      "each_part", "parts", "absolute?", "relative?"
    ]
}

/** Holds if the method `d` calls a test on the variable `name` or with it as an argument. */
predicate testsVariable(Ast::Def d, string name) {
  exists(Ast::Call test, Ast::Var v |
    enclosingDef(test) = d and
    isTestName(test.getName()) and
    v.getName() = name and
    (v = test.getObj() or v = test.getArgs(_))
  )
}

/** Holds if `n` is a call that quotes an SQL name: see `sqlIdentifierQuote`. */
predicate isQuotedSqlName(Ast::AstNode n) { sqlIdentifierQuote(n.(Ast::Call).getName()) }
