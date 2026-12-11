/**
 * @name Path joined from a value with no check
 * @description A File.join with a local value (not a literal, not an
 *              instance variable) in a def that never calls starts_with?.
 *              Syntax only: it cannot tell what starts_with? was called on.
 * @kind table
 * @id crystal/demo/unchecked-path
 */

import Crystal

from Call join, Arg a
where
  join.getReceiver() = "File" and
  join.getName() = "join" and
  a = join.getArg(_) and
  not a.isStringLiteral() and
  not a.getText().matches("@%") and
  not exists(Call check |
    check.getScope() = join.getScope() and check.getName() = "starts_with?"
  )
select join.getLocation().getFile().getRelativePath() as file,
  join.getLocation().getStartLine() as line, join.getScope() as scope, a.getText() as value
order by file, line
