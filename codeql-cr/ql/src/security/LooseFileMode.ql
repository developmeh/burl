/**
 * @name A file or directory made with the default mode in a shared or private place
 * @description `File.write`, `File.open` with a mode that writes or
 *              appends, `Dir.mkdir` or `Dir.mkdir_p`, on a path that holds
 *              `Dir.tempdir` or a name with `tmp`, `temp`, `spool` or
 *              `config` as a word, and that gives no mode (`perm`, or
 *              `mode` for a directory). Crystal's defaults are 0o644 for a
 *              file and 0o777 for a directory, before the umask. The path
 *              is followed as LocalFlow.qll follows a value, and a call on
 *              a type `privateFileType` names (SecurityNames.qll; none by
 *              default), or one inside its block, is passed over.
 *              `File.tempfile` is left out: it creates with 0o600. Syntax
 *              only: a mode given by `File.chmod` afterwards is not seen,
 *              and a place is known by its name alone.
 * @kind table
 * @id crystal/security/loose-file-mode
 */

import Crystal
import SecuritySyntax
import LocalFlow
import SecurityNames

/** Holds if `name`, split at `_`, has `tmp`, `temp`, `tempdir`, `spool` or `config` as a word, in any case. */
bindingset[name]
predicate isPlaceName(string name) {
  name.toLowerCase().regexpMatch("(.*_)?(tmp|temp|tempdir|spool|config)(_.*)?")
}

/** Holds if `n` names a place where a file's mode matters: `what` says how. */
predicate isPlace(Ast::AstNode n, string what) {
  isCallOn(n, "Dir", "tempdir") and what = "Dir.tempdir"
  or
  not isCallOn(n, "Dir", "tempdir") and
  what = describe(n) and
  (
    isPlaceName(n.(Ast::Var).getName()) or
    isPlaceName(n.(Ast::InstanceVar).getName().suffix(1)) or
    isPlaceName(n.(Ast::Call).getName()) or
    isPlaceName(n.(Ast::Path).getNames(_))
  )
}

/** Holds if `name` is a `privateFileType`, alone or inside a namespace. */
bindingset[name]
predicate isPrivateTypeName(string name) {
  exists(string t | privateFileType(t) | name = t or name.matches("%::" + t))
}

/** Holds if `n` is a call on a `privateFileType`, or written inside the block of one. */
predicate isPrivateMade(Ast::AstNode n) {
  isPrivateTypeName(pathName(n.(Ast::Call).getObj()))
  or
  exists(Ast::Call p | isPrivateTypeName(pathName(p.getObj())) and n.getParent+() = p.getBlock())
}

/** Holds if the place `place` reaches `n`. */
predicate placeReaches(Ast::AstNode place, Ast::AstNode n) {
  isPlace(place, _) and n = place
  or
  exists(Ast::AstNode mid | placeReaches(place, mid) and localStep(mid, n) and not isPrivateMade(n))
}

/** Holds if `c` makes a file or directory at `path` and gives it no mode: `how` names it. */
predicate makesWithDefaultMode(Ast::Call c, Ast::AstNode path, string how) {
  path = c.getArgs(0) and
  (
    isCallOn(c, "File", "write") and
    not exists(c.getArgs(2)) and
    not c.getNamedArgs(_).getName() = "perm" and
    how = "File.write"
    or
    isCallOn(c, "File", "open") and
    c.getArgs(1).(Ast::StringLiteral).getValue().regexpMatch(".*[wa].*") and
    not exists(c.getArgs(2)) and
    not c.getNamedArgs(_).getName() = "perm" and
    how = "File.open \"" + c.getArgs(1).(Ast::StringLiteral).getValue() + "\""
    or
    exists(string m | m = ["mkdir", "mkdir_p"] |
      isCallOn(c, "Dir", m) and
      not exists(c.getArgs(1)) and
      not c.getNamedArgs(_).getName() = "mode" and
      how = "Dir." + m
    )
  )
}

from Ast::Call c, Ast::AstNode path, string how, Ast::AstNode place, string what, Location l
where
  makesWithDefaultMode(c, path, how) and
  not isPrivateMade(c) and
  placeReaches(place, path) and
  isPlace(place, what) and
  l = c.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, scopeName(c) as scope, how,
  what as named_place
order by file, line, named_place
