/**
 * @name Calls with the name of a macro
 * @description Every call whose name is a macro's: one defined in the database, or one of
 *              the standard library's that a program calls with no receiver, such as
 *              `getter` and `record`. By name only: the parser cannot tell a call to a
 *              macro from a call to a method of the same name, and `inDatabase` counts the
 *              macros of that name it could be. Read from the parser's tree alone, so it
 *              holds for every database. `MacroExpansions.ql` lists the calls the compiler
 *              did expand.
 * @kind table
 * @id crystal/macros/possible-calls
 */

import Macros

from PossibleMacroCall c, Location l
where l = c.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line,
  l.getStartColumn() as column, c.getName() as name, count(c.getAPossibleTarget()) as inDatabase
  order by file, line, column
