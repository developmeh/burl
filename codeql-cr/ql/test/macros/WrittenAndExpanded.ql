/**
 * @name Written and expanded nodes, by class
 * @description A control for the tests here: for each class of node, how many `Ast::` holds
 *              and how many `AllAst::` holds. The difference is the expanded code.
 * @kind table
 */

import Macros

from string nodeClass, int written, int all
where
  all = strictcount(AllAst::AstNode n | n.getNodeClass() = nodeClass) and
  written = count(Ast::AstNode n | n.getNodeClass() = nodeClass)
select nodeClass, written, all, all - written as expanded order by nodeClass
