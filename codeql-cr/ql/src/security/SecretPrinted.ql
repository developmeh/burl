/**
 * @name A secret written to output, a log, a span or an error
 * @description A value named like a secret (`code`, `secret`, `seed`,
 *              `token`, `passphrase`, `password` or `private_key`, as
 *              words of a local, instance variable or call name) that
 *              reaches `puts`, `print`, `p` or `pp` (bare, or on `STDOUT`
 *              or `STDERR`), a `Log` call, a span attribute
 *              (`attributes[key] = value`), or the message of a raised
 *              error (`raise "..."`, or `<Name>Error.new(...)` and the
 *              like). Followed as LocalFlow.qll follows a value, and
 *              passed over once it is turned into a number or a Bool
 *              (`size`, `empty?`, ...). Syntax only: the name is all it
 *              reads, so a status code is a row and a secret kept under
 *              another name is not, and a helper that writes its argument
 *              is not followed unless it is a method of the same class.
 *              A call is taken to give back what it was given, so a secret
 *              handed to a call can seem to reach that call's answer.
 * @kind table
 * @id crystal/security/secret-printed
 */

import Crystal
import SecuritySyntax
import SecuritySinks
import LocalFlow

/** Holds if `name`, split at `_`, names a secret: one of the words, in any case. */
bindingset[name]
predicate isSecretName(string name) {
  name.toLowerCase()
      .regexpMatch("(.*_)?(code|codes|secret|secrets|seed|token|tokens|passphrase|password|private_key)(_.*)?\\??")
}

/** Holds if `n` is named like a secret. */
predicate isSecret(Ast::AstNode n) {
  isSecretName(n.(Ast::Var).getName()) or
  isSecretName(n.(Ast::InstanceVar).getName().suffix(1)) or
  isSecretName(n.(Ast::Call).getName())
}

/** Holds if `n` is where a value is written out: `written_to` names it. */
predicate isOutput(Ast::AstNode n, string written_to) {
  exists(Ast::Call c | n = c.getArgs(_) or n = c.getBlock().getBody() |
    n = c.getArgs(_) and
    c.getName() = ["puts", "print", "p", "pp", "printf"] and
    (not exists(c.getObj()) or pathName(c.getObj()) = ["STDOUT", "STDERR"]) and
    written_to = c.getName()
    or
    c.getName() = ["trace", "debug", "info", "notice", "warn", "error", "fatal"] and
    (
      pathName(c.getObj()).regexpMatch("(.*::)?Log")
      or
      pathName(c.getObj().(Ast::Call).getObj()).regexpMatch("(.*::)?Log")
      or
      c.getObj().(Ast::Var).getName() = ["log", "logger"]
    ) and
    written_to = "Log." + c.getName()
    or
    c.getName() = "[]=" and
    c.getObj().(Ast::Call).getName() = "attributes" and
    n = c.getArgs(1) and
    written_to = "span attribute"
    or
    n = c.getArgs(_) and
    not exists(c.getObj()) and
    c.getName() = "raise" and
    not n.(Ast::Call).getName() = "new" and
    written_to = "raise"
    or
    n = c.getArgs(_) and
    c.getName() = "new" and
    pathName(c.getObj()).regexpMatch("(.*::)?[A-Za-z]*(Error|Exception|Refused)") and
    written_to = pathName(c.getObj()) + ".new"
  )
}

/** Holds if the secret `s` reaches `n`, still holding its text. */
predicate secretReaches(Ast::AstNode s, Ast::AstNode n) {
  isSecret(s) and n = s
  or
  exists(Ast::AstNode mid | secretReaches(s, mid) and localStep(mid, n) and not isBarrier(n, "sql"))
}

from Ast::AstNode secret, Ast::AstNode out, string written_to, Location l
where
  isOutput(out, written_to) and
  secretReaches(secret, out) and
  // The secret named where it is written, not each read before it.
  not exists(Ast::AstNode nearer | isSecret(nearer) and secretReaches(secret, nearer) and nearer != secret and secretReaches(nearer, out)) and
  l = out.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, scopeName(out) as scope,
  written_to, describe(secret) as secret_name
order by file, line, secret_name
