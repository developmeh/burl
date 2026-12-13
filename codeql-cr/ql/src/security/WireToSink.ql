/**
 * @name A value parsed from JSON reaches a statement, a path or a command
 * @description A value that comes out of `JSON.parse`, `from_json` or
 *              `JSON::PullParser.new`, whatever was parsed, that reaches
 *              the places `LocalTaint` looks at: the text of an SQL
 *              statement (a table or column name pasted in among them), a
 *              part of a path after the first, or a command. Followed as
 *              LocalFlow.qll follows a value, and stopped where it stops
 *              one. Also stopped where the method tests the same
 *              expression, written the same way, against a constant list:
 *              `LIST.includes?(x)` or `x.in?(LIST)`. Syntax only: a test
 *              in another method, or of another spelling of the value, is
 *              not seen, a test written after the statement still counts,
 *              and a value kept in an instance variable is lost.
 * @kind table
 * @id crystal/security/wire-to-sink
 */

import Crystal
import SecuritySyntax
import SecuritySinks
import LocalFlow

/** Holds if `n` is where a value is parsed out of JSON: `what` names how. */
predicate isParsed(Ast::Call n, string what) {
  isCallOn(n, "JSON", "parse") and what = "JSON.parse"
  or
  n.getName() = "from_json" and what = describe(n.getObj()) + ".from_json"
  or
  isCallOn(n, "JSON::PullParser", "new") and what = "JSON::PullParser.new"
}

/** Holds if the method around `n` tests `n`, written as `n` is, against a constant list. */
predicate testedAgainstList(Ast::AstNode n) {
  exists(Ast::Call test, Ast::AstNode tested |
    enclosingDef(test) = enclosingDef(n) and
    (
      test.getName() = "includes?" and test.getObj() instanceof Ast::Path and tested = test.getArgs(0)
      or
      test.getName() = "in?" and test.getArgs(0) instanceof Ast::Path and tested = test.getObj()
    ) and
    describe(tested) = describe(n) and
    tested != n
  )
}

/** Holds if a value parsed at `source` reaches `n` and can still do harm of kind `kind`. */
predicate parsedFlowsTo(Ast::Call source, Ast::AstNode n, string kind) {
  isParsed(source, _) and n = source and kind = ["shell", "sql", "path"]
  or
  exists(Ast::AstNode mid |
    parsedFlowsTo(source, mid, kind) and
    localStep(mid, n) and
    not isBarrier(n, kind) and
    not testedAgainstList(n)
  )
}

from Ast::Call source, string what, Ast::AstNode sink, string kind, Ast::Call c, string how, Location l
where
  isParsed(source, what) and
  isSink(sink, kind, c, how) and
  parsedFlowsTo(source, sink, kind) and
  l = c.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, scopeName(c) as scope, kind,
  how, what, source.getLocation().getStartLine() as parsed_at
order by file, line, kind, parsed_at
