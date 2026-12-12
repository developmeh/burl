/**
 * @name File path joined from a value with no check
 * @description A path made by `File.join`, `Path.new` or `Path[...]`, or a
 *              string with `/` in it handed to `File`, `Dir` or `FileUtils`
 *              as the path,
 *              where a part after the first is a local variable or the
 *              result of a call, and the method never tests that part.
 *              Syntax only: "tests" means the method calls one of a few
 *              methods by name (`starts_with?`, `includes?`, `=~`, ...) on
 *              the same variable or with it as an argument, whatever the
 *              test is for. The first part is taken as the base directory
 *              and is not looked at. Neither is a constant, an instance
 *              variable or a `File.basename(...)`.
 * @kind table
 * @id crystal/security/unchecked-path-join
 */

import Crystal
import SecuritySyntax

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
  v.(Ast::Call).getName() = "basename"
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

from Ast::Call c, string how, Ast::AstNode v, Location l
where
  v = valueIn(joinedPart(c, how)) and
  not isPassedOver(v) and
  not testsVariable(enclosingDef(c), v.(Ast::Var).getName()) and
  l = c.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, scopeName(c) as scope, how,
  describe(v) as value
order by file, line, value
