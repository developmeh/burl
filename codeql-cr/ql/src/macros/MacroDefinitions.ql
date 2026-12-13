/**
 * @name Macro definitions
 * @description Every `macro` in the code as written, in file and line order, with its name
 *              and how many parameters it takes. `hook` is yes for a macro the compiler
 *              calls by itself, such as `inherited` or `method_missing`. Read from the
 *              parser's tree alone, so it holds for every database.
 * @kind table
 * @id crystal/macros/definitions
 */

import Macros

from Ast::Macro m, Location l, string hook
where
  l = m.getLocation() and
  if m instanceof HookMacro then hook = "yes" else hook = "no"
select l.getFile().getRelativePath() as file, l.getStartLine() as line,
  l.getStartColumn() as column, m.getName() as name, count(m.getArgs(_)) as parameters, hook
  order by file, line, column
