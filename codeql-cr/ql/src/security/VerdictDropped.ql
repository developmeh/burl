/**
 * @name A check whose answer is dropped
 * @description A call to `verify?`, `verified?`, `valid?`,
 *              `valid_revocation?`, `linked?`, `stopped?` or
 *              `constant_time_compare` written as a statement of its own,
 *              with more statements after it, so its answer is read by
 *              nothing. Syntax only: the last statement of a body is taken
 *              as used, because a method or a branch gives it back, so a
 *              check dropped as the last statement of a block whose value
 *              is thrown away is not seen. A call is matched by its name.
 * @kind table
 * @id crystal/security/verdict-dropped
 */

import Crystal
import SecuritySyntax

/** Holds if `name` is a method whose answer is a verdict. */
predicate isVerdictName(string name) {
  name =
    [
      "verify?", "verified?", "valid?", "valid_revocation?", "linked?", "stopped?",
      "constant_time_compare"
    ]
}

from Ast::Call c, Ast::Expressions body, int i, Location l
where
  isVerdictName(c.getName()) and
  body.getExpressions(i) = c and
  exists(body.getExpressions(i + 1)) and
  l = c.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, scopeName(c) as scope,
  describe(c) as call
order by file, line
