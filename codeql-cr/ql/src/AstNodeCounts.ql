/**
 * @name AST node counts
 * @description How many nodes the database holds of each class of the syntax tree, and how
 *              many of them have a location, which should be all of them.
 *              demo/ast-query.sh compares the counts with the rows of the extractor's TRAP,
 *              to check that the CodeQL CLI reads the AST tables as they were written.
 * @kind table
 * @id crystal/ast-node-counts
 */

import Crystal

from string nodeClass, int nodes, int located
where
  nodes = strictcount(Ast::AstNode n | n.getNodeClass() = nodeClass) and
  located = count(Ast::AstNode n | n.getNodeClass() = nodeClass and exists(n.getLocation()))
select nodeClass, nodes, located order by nodeClass
