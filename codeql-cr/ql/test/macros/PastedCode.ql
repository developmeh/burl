/**
 * @name Written code the compiler pasted into an expansion
 * @description A control for the tests here: the nodes of expanded code that keep a place
 *              in the written code, because the macro pasted an argument or a block. The
 *              place is where the code was written, and `nodes` is how many nodes of that
 *              class the expansion has from that place: 2 where the macro pasted it twice.
 * @kind table
 */

import Macros

from string file, int line, int column, string nodeClass, string expansion, int nodes
where
  nodes =
    strictcount(AllAst::AstNode n, Location l |
      n.getLocationOrigin() = 4 and
      l = n.getLocation() and
      file = l.getFile().getRelativePath() and
      line = l.getStartLine() and
      column = l.getStartColumn() and
      nodeClass = n.getNodeClass() and
      expansion = expansionOf(n).toString()
    )
select file, line, column, nodeClass, expansion, nodes order by
    file, line, column, nodeClass, expansion
