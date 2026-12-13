/**
 * @name Every place a program listens
 * @description Not a defect query: an inventory. Each `TCPServer.new`,
 *              `UNIXServer.new`, `bind_tcp`, `bind_unix` and `bind` call,
 *              with the expressions it is given as its address, so that a
 *              new listener shows as a new row in a diff of the rows.
 *              `bind` is matched by its name alone, on any receiver.
 *              Syntax only: what the address holds is not followed.
 * @kind table
 * @id crystal/security/listeners
 */

import Crystal
import SecuritySyntax

/** Holds if `c` starts listening: `how` names the way it is written. */
predicate listens(Ast::Call c, string how) {
  exists(string type | type = ["TCPServer", "UNIXServer"] |
    pathName(c.getObj()).regexpMatch("(.*::)?" + type) and
    c.getName() = "new" and
    how = type + ".new"
  )
  or
  c.getName() = ["bind_tcp", "bind_unix", "bind"] and
  exists(c.getObj()) and
  exists(c.getArgs(0)) and
  how = c.getName()
}

/** Gets the expressions `c` is given, as written, joined with commas: positional first, then named (numbered from 100 so they sort after). */
string address(Ast::Call c) {
  result =
    concat(int i, string a |
      a = describe(c.getArgs(i))
      or
      exists(Ast::NamedArgument n | n = c.getNamedArgs(i - 100) | a = n.getName() + ": " + describe(n.getValue()))
    |
      a, ", " order by i
    )
}

from Ast::Call c, string how, Location l
where
  listens(c, how) and
  l = c.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, scopeName(c) as scope, how,
  address(c) as address
order by file, line
