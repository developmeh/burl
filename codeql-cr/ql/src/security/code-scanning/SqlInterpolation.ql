/**
 * @name SQL built by interpolation
 * @description A call that runs SQL, given a string with an expression
 *              pasted into it that is not text the source fixes. One alert
 *              per call. Syntax only; see the table query of the same name
 *              for the full reading.
 * @kind problem
 * @problem.severity warning
 * @security-severity 5.0
 * @precision low
 * @id crystal/security/sql-interpolation-alert
 * @tags security
 *       external/cwe/cwe-089
 */

import Crystal
import SecuritySyntax
import SecuritySinks

/**
 * Holds if the text written just before `index` in `sql` ends where SQL
 * expects a name: after `FROM`, `JOIN`, `INTO`, `UPDATE`, `TABLE`,
 * `INDEX`, `VIEW`, `EXISTS`, `COLUMN` or `SET`, right after a `.`, or
 * inside a `"`, `` ` `` or `[` quote.
 */
predicate isIdentifierSlot(Ast::StringInterpolation sql, int index) {
  exists(pastedAt(sql, index)) and
  exists(string before |
    before = sql.getExpressions(index - 1).(Ast::StringLiteral).getValue() and
    before
        .regexpMatch("(?is).*(\\b(from|join|into|update|table|index|view|exists|column|set)\\s+|[\"`\\[.])")
  )
}

/** Gets `an identifier` or `a value`, for what is pasted at `index` in `sql`. */
string slotKind(Ast::StringInterpolation sql, int index) {
  exists(pastedAt(sql, index)) and
  if isIdentifierSlot(sql, index) then result = "an identifier" else result = "a value"
}

/** Holds if `e` is pasted at `index` into the statement `sql` of `c` and is not fixed text. */
predicate pastedUnfixed(Ast::Call c, Ast::StringInterpolation sql, int index, Ast::AstNode e) {
  sqlStatement(c, sql, _) and
  e = pastedAt(sql, index) and
  not isFixedText(e) and
  not isQuotedSqlName(e) and
  not listGuards(e, e.(Ast::Var).getName())
}

from Ast::Call c, string why, int n, string pasted, string verb
where
  why = strictconcat(string w | sqlStatement(c, _, w) | w, "; ") and
  n = strictcount(Ast::AstNode e | pastedUnfixed(c, _, _, e)) and
  pasted =
    strictconcat(Ast::StringInterpolation sql, int i, Ast::AstNode e |
      pastedUnfixed(c, sql, i, e)
    |
      describe(e) + " (" + slotKind(sql, i) + ")", ", " order by e.getLocation().getStartLine(), e.getLocation().getStartColumn()
    ) and
  (if n = 1 then verb = "is" else verb = "are")
select c,
  "SQL built by interpolation (" + why + "): " + pasted + " " + verb + " pasted into a string run as SQL." +
    macroBranchNote(c)
