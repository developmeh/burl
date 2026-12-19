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
 *              variable, a `File.basename(...)` pasted between literal
 *              text on both sides (a bare one can be `..`: the basename of
 *              `a/..`), a hex digest (`hexdigest`, a slice of one, or a
 *              local the method assigns only that), or the process id or
 *              random text that cannot hold a `/` (`Process.pid`,
 *              `Random::Secure.hex` or `.urlsafe_base64`), a number (`to_i`, a parameter
 *              restricted to a number type, `to_s` of one, ...), or text the
 *              source fixes, also through a local assigned only that.
 * @kind table
 * @id crystal/security/unchecked-path-join
 */

import Crystal
import SecuritySyntax
import SecuritySinks

from Ast::Call c, string how, Ast::AstNode v, Location l
where
  v = valueIn(joinedPart(c, how)) and
  not isPassedOver(v) and
  not testGuards(c, keyOf(v)) and
  not isContainmentGuardedJoin(c) and
  not isInlineContainedJoin(c) and
  l = c.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, scopeName(c) as scope, how,
  describe(v) as value
order by file, line, value
