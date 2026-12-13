/**
 * @name What each expansion is linked to
 * @description A control for the tests here: for each expansion, the node that was
 *              expanded and whether it is written code or another expansion's, the class
 *              of the root of what came out, and the line of the written node it all
 *              started from.
 * @kind table
 */

import Macros

from MacroExpansion e, AllAst::AstNode node, string nodeIs
where
  node = e.getNode() and
  if node.isExpanded()
  then nodeIs = "line " + node.getTextStartLine() + " of " + e.getParent().toString()
  else nodeIs = "written"
select e.getSite().getStartLine() as line, e.toString() as expansion, e.getFirstLine() as firstLine,
  node.getNodeClass() as nodeClass, nodeIs, e.getRoot().getNodeClass() as root,
  writtenOriginOf(e.getRoot()).getLocation().getStartLine() as startedFromLine order by
    line, nodeIs, firstLine
