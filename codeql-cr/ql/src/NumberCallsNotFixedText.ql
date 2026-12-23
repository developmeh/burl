/**
 * @name Calls that give a number or a Bool by their name and are not fixed text
 * @description Not a defect query: a proof kept as a query. Each call whose
 *              name alone says it gives back a number or a Bool
 *              (`givesNumberOrBool`) and that `isFixedText` does not hold
 *              for. While this has no rows, a stop for such calls by name
 *              adds nothing to the stop for fixed text.
 * @kind table
 * @id crystal/number-calls-not-fixed-text
 */

import Crystal
import SecuritySyntax

from Ast::Call c
where
  givesNumberOrBool(c.getName()) and
  not isFixedText(c)
select c.getLocation().getFile().getRelativePath() as file, c.getLocation().getStartLine() as line,
  c.getName() as name
