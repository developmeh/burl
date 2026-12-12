/**
 * @name Def nodes
 * @description Every node of the class `Crystal::Def`, in file and line order, with its name:
 *              each method, wherever it is written, and each proc literal, whose Def the
 *              compiler names `->`. The same query with another class of Ast.qll in place
 *              of `Ast::Def` lists that class's nodes.
 * @kind table
 * @id crystal/def-nodes
 */

import Crystal

from Ast::Def d, Location l
where l = d.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line,
  l.getStartColumn() as column, d.getName() as name
order by file, line, column
