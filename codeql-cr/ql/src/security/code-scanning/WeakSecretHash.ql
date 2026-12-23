/**
 * @name A secret hashed with MD5 or SHA-1
 * @description A value named like a secret (a password, a passphrase, a
 *              token, an API key, a private key) that is hashed with MD4,
 *              MD5 or SHA-1. Syntax only: the name is all it reads.
 * @kind problem
 * @problem.severity warning
 * @security-severity 7.5
 * @precision low
 * @id crystal/security/weak-secret-hash-alert
 * @tags security
 *       external/cwe/cwe-327
 *       external/cwe/cwe-328
 */

import Crystal
import SecuritySyntax
import NarrowSteps

/** Holds if one of the words of `name`, split at `_`, names a secret. */
bindingset[name]
predicate isSecretWord(string name) {
  name.toLowerCase()
      .regexpMatch("@{0,2}(.*_)?(password|passwd|pwd|passphrase|secret|token|api_key|apikey|credential|private_key)s?(_.*)?\\??")
}

/** Gets the name `n` is written with: a local's, an instance variable's, a getter's, or a literal key's. */
string writtenName(Ast::AstNode n) {
  result = [n.(Ast::Var).getName(), n.(Ast::InstanceVar).getName()]
  or
  exists(Ast::Call c | c = n |
    not exists(c.getArgs(_)) and not exists(c.getBlock()) and result = c.getName()
    or
    c.getName() = ["[]", "[]?"] and
    result = [c.getArgs(0).(Ast::StringLiteral).getValue(), c.getArgs(0).(Ast::SymbolLiteral).getValue()]
  )
}

/** Holds if `n` is named like a secret. */
predicate isSecret(Ast::AstNode n) { isSecretWord(writtenName(n)) }

/** Holds if `to` still holds the text of `src`, itself or as a part. */
predicate secretStep(Ast::AstNode src, Ast::AstNode to) {
  narrowStep(src, to)
  or
  exists(Ast::Call c | c = to |
    c.getName() = ["to_s", "to_slice", "bytes", "encode", "strip", "chomp", "downcase", "not_nil!"] and
    src = c.getObj()
    or
    c.getName() = "+" and src = [c.getObj(), c.getArgs(0)]
  )
}

/** Holds if the secret `secret` is what `n` holds, or a part of it. */
predicate secretReaches(Ast::AstNode secret, Ast::AstNode n) {
  isSecret(secret) and n = secret
  or
  exists(Ast::AstNode mid | secretReaches(secret, mid) and secretStep(mid, n))
}

/** Holds if `c` makes a digest of the weak hash `hash`, to be given its data later. */
predicate makesDigest(Ast::Call c, string hash) {
  c.getName() = "new" and
  (
    hash = pathName(c.getObj()) and hash = ["Digest::MD5", "Digest::SHA1"]
    or
    pathName(c.getObj()) = "OpenSSL::Digest" and
    hash = c.getArgs(0).(Ast::StringLiteral).getValue().toUpperCase() and
    hash = ["MD4", "MD5", "SHA1"]
  )
}

/** Holds if `c` gives the digest it is called on more data. */
predicate addsData(Ast::Call c) { c.getName() = ["update", "<<"] }

/** Holds if `n` holds a digest of the weak hash `hash`. */
predicate isDigest(Ast::AstNode n, string hash) {
  makesDigest(n, hash)
  or
  exists(Ast::AstNode mid | isDigest(mid, hash) |
    narrowStep(mid, n)
    or
    addsData(n) and mid = n.(Ast::Call).getObj()
  )
}

/** Holds if `c` is a one-call digest: `Digest::MD5.hexdigest(...)`. */
predicate isWholeDigest(Ast::Call c, string hash) {
  hash = pathName(c.getObj()) and
  (
    hash = ["Digest::MD5", "Digest::SHA1"] and c.getName() = ["digest", "hexdigest", "base64digest"]
    or
    hash = ["OpenSSL::MD5", "OpenSSL::SHA1"] and c.getName() = "hash"
  )
}

/** Holds if the call `c` hashes `data` with the weak hash `hash`. */
predicate hashes(Ast::Call c, Ast::AstNode data, string hash) {
  isWholeDigest(c, hash) and data = c.getArgs(0)
  or
  addsData(c) and
  data = c.getArgs(0) and
  (
    isDigest(c.getObj(), hash)
    or
    // Digest::MD5.hexdigest { |d| d << data }
    exists(Ast::Call whole, Ast::Block b |
      isWholeDigest(whole, hash) and
      b = whole.getBlock() and
      b.getArgs(0).getName() = c.getObj().(Ast::Var).getName() and
      c.getParent*() = b.getBody()
    )
  )
}

from Ast::Call c, string hash, string names
where
  hashes(c, _, hash) and
  names =
    strictconcat(Ast::AstNode secret, Ast::AstNode data |
      hashes(c, data, hash) and secretReaches(secret, data)
    |
      writtenName(secret), ", "
    )
select c, "A secret (" + names + ") is hashed with " + hash + "." + macroBranchNote(c)
