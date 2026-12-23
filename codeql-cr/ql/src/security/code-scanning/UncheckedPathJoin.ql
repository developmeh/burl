/**
 * @name File path joined from a value with no check
 * @description A path built from a value that the method never tests, and
 *              then opened, read, written, listed, moved or removed by a
 *              call on `File`, `Dir` or `FileUtils`. Syntax only; see the
 *              table query of the same name for the full reading.
 * @kind problem
 * @problem.severity warning
 * @security-severity 4.3
 * @precision low
 * @id crystal/security/unchecked-path-join-alert
 * @tags security
 *       external/cwe/cwe-022
 */

import Crystal
import SecuritySyntax
import SecuritySinks
import LocalFlow

/** Holds if `c` uses the file system at the path it is given: opens, reads, writes, lists, moves or removes. */
predicate isFileSystemUse(Ast::Call c) {
  pathName(c.getObj()) = ["File", "Dir", "FileUtils"] and
  c.getName() =
    [
      "open", "new", "read", "read_lines", "each_line", "write", "append", "delete", "delete?",
      "rename", "copy", "link", "symlink", "touch", "chmod", "chown", "children", "each_child",
      "entries", "glob", "mkdir", "mkdir_p", "rmdir", "rm", "rm_r", "rm_rf", "cp", "cp_r", "mv",
      "ln", "ln_s", "ln_sf"
    ]
}

/** Holds if the path `join` builds reaches `n`, as LocalFlow follows a value. */
predicate joinReaches(Ast::Call join, Ast::AstNode n) {
  exists(joinedPart(join, _)) and n = join
  or
  exists(Ast::AstNode mid | joinReaches(join, mid) and localStep(mid, n))
}

/** Holds if the path `c` builds is used by a call on the file system: `c` itself, or a later one. */
predicate reachesFileSystem(Ast::Call c) {
  isFileSystemUse(c) and exists(pastedAt(pathArgument(c), _))
  or
  exists(Ast::Call use | isFileSystemUse(use) and use != c and joinReaches(c, pathArgument(use)))
}

from Ast::Call c, string how, Ast::AstNode v
where
  v = valueIn(joinedPart(c, how)) and
  not isPassedOver(v) and
  not testGuards(c, keyOf(v)) and
  not isContainmentGuardedJoin(c) and
  not isInlineContainedJoin(c) and
  reachesFileSystem(c)
select c, "Path joined from an unchecked value (" + how + "): " + describe(v) + "." + macroBranchNote(c)
