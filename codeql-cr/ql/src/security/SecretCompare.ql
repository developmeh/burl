/**
 * @name A secret compared with == or !=
 * @description An `==` or `!=` where one side is named like a secret
 *              (`code`, `token`, `cookie`, `secret`, `proof`, `mac`,
 *              `hmac` or `signature` as a word of a local, instance
 *              variable, call or constant name) and the other side is not
 *              a literal or a constant. Such a compare can return as soon
 *              as one byte differs; `Crypto::Subtle.constant_time_compare`
 *              does not. Syntax only: the name is all it reads, so a
 *              status code is a row when compared with a local, and a
 *              secret kept under another name is not seen.
 * @kind table
 * @id crystal/security/secret-compare
 */

import Crystal
import SecuritySyntax

/** Gets the name `n` is written with: a local, instance or class variable, call or constant. */
string nameOf(Ast::AstNode n) {
  result = n.(Ast::Var).getName() or
  result = n.(Ast::InstanceVar).getName().suffix(1) or
  result = n.(Ast::ClassVar).getName().suffix(2) or
  result = n.(Ast::Call).getName() or
  exists(Ast::Path p | p = n | result = p.getNames(max(int i | exists(p.getNames(i)))))
}

/** Holds if `n` is named like a secret: one of the words, split at `_`, in any case. */
predicate namedLikeSecret(Ast::AstNode n) {
  nameOf(n)
      .toLowerCase()
      .regexpMatch("(.*_)?(code|token|cookie|secret|proof|mac|hmac|signature)(_.*)?\\??")
}

/** Holds if `n` is a value written in the source: a literal of any kind, or a constant. */
predicate isWrittenValue(Ast::AstNode n) {
  n instanceof Ast::StringLiteral or
  isFixedValue(n) or
  n instanceof Ast::Path
}

from Ast::Call c, Ast::AstNode secret, Ast::AstNode other, Location l
where
  c.getName() = ["==", "!="] and
  (
    secret = c.getObj() and other = c.getArgs(0)
    or
    secret = c.getArgs(0) and other = c.getObj() and not namedLikeSecret(other)
  ) and
  namedLikeSecret(secret) and
  not isWrittenValue(other) and
  l = c.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, scopeName(c) as scope,
  c.getName() as op, describe(secret) as secret_side, describe(other) as other_side
order by file, line, secret_side
