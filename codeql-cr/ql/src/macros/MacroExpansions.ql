/**
 * @name Macro expansions
 * @description Every node the compiler expanded, in file and line order of where it is in
 *              the written code: what kind of expansion, which macro, where the macro is
 *              defined, how many expansions deep, how many times the compiler made it, in
 *              how many of the loaded runs, how many nodes of code came out, and the first
 *              line of that code. Read from the expansion pass, so it has rows only for a database that expansions were
 *              loaded into, and only for code the compiler reached in those runs.
 * @kind table
 * @id crystal/macros/expansions
 */

import Macros

from MacroExpansion e, Location l, string definedIn
where
  l = e.getSite() and
  (
    definedIn = e.getMacro().getLocation().getFile().getRelativePath() + ":" + e.getMacroLine()
    or
    not exists(e.getMacro()) and definedIn = e.getMacroFile() + ":" + e.getMacroLine()
    or
    not exists(e.getMacroFile()) and definedIn = ""
  )
select l.getFile().getRelativePath() as file, l.getStartLine() as line,
  l.getStartColumn() as column, e.getKind() as kind, e.getMacroName() as name, definedIn,
  count(e.getParent+()) as depth, e.getTimes() as times, count(e.getARun()) as runs,
  count(e.getANode()) as nodes, e.getFirstLine() as firstLine order by
    file, line, column, depth, name, firstLine
