/**
 * @name A value put into HTML without escaping
 * @description A value in a string of HTML that is not `HTML.escape(...)`
 *              or a call with no receiver named `escape`, `escape_html` or
 *              `html_escape`: pasted with `#{...}` into a string whose
 *              written text holds the start of an HTML tag (`<` or `</` and
 *              the name of an HTML element, or `<!`), or appended with `<<`
 *              to a string that such text is appended to in the same
 *              method. A literal or constant is passed over, as text the
 *              source fixes. Syntax only: a value escaped on an earlier
 *              line is still a row, so is a number, and a placeholder that
 *              shares an element's name (`<time>`) is read as a tag. Not
 *              seen: HTML joined with `+` or `join`, a method that appends
 *              values to a string it was given and no tag, and `print`,
 *              `puts` and `write`.
 * @kind table
 * @id crystal/security/unescaped-html
 */

import Crystal
import SecuritySyntax

/**
 * Holds if `text` holds the start of an HTML tag: `<` or `</` and the name
 * of an HTML element, or `<!`. A placeholder such as `<path>` in a usage
 * line is not one.
 */
bindingset[text]
predicate holdsTag(string text) {
  text.regexpMatch("(?is).*<(!|/?(a|abbr|article|aside|b|blockquote|body|br|button|caption|code|col|dd|details|div|dl|dt|em|figure|footer|form|h[1-6]|head|header|hr|html|i|img|input|kbd|label|li|link|main|mark|meta|nav|ol|option|p|pre|q|s|script|section|select|small|span|strong|style|sub|summary|sup|svg|table|tbody|td|template|textarea|tfoot|th|thead|time|title|tr|u|ul)\\b).*")
}

/** Holds if `e` is a string whose written text holds the start of a tag. */
predicate looksLikeHtml(Ast::AstNode e) {
  holdsTag(e.(Ast::StringLiteral).getValue())
  or
  holdsTag(e.(Ast::StringInterpolation).getExpressions(_).(Ast::StringLiteral).getValue())
}

/** Holds if `c` is written `x << value`. */
predicate isAppend(Ast::Call c) { c.getName() = "<<" and exists(c.getObj()) }

/** Gets what the chain of appends ending in `c` appends to: `io` in `io << a << b`. */
Ast::AstNode bufferOf(Ast::Call c) {
  isAppend(c) and
  (
    result = bufferOf(c.getObj())
    or
    not isAppend(c.getObj()) and result = c.getObj()
  )
}

/** Gets the name of the local or variable `n`. */
string variableName(Ast::AstNode n) {
  result = n.(Ast::Var).getName()
  or
  result = n.(Ast::InstanceVar).getName()
  or
  result = n.(Ast::ClassVar).getName()
}

/** Gets what is appended when `e` is: `e` itself, or what a branch of it gives. */
Ast::AstNode branchOf(Ast::AstNode e) {
  not e instanceof Ast::If and
  not e instanceof Ast::Unless and
  not e instanceof Ast::Case and
  not e instanceof Ast::Expressions and
  result = e
  or
  result = branchOf(bodyValue([e.(Ast::If).getThen(), e.(Ast::If).getElse()]))
  or
  result = branchOf(bodyValue([e.(Ast::Unless).getThen(), e.(Ast::Unless).getElse()]))
  or
  result = branchOf(bodyValue([e.(Ast::Case).getWhens(_).getBody(), e.(Ast::Case).getElse()]))
  or
  result = branchOf(bodyValue(e.(Ast::Expressions)))
}

/**
 * Holds if `value` is appended to the variable `name` of `scope`, in the
 * method or, outside any, in the block or file that holds it.
 */
predicate appended(Ast::AstNode scope, string name, Ast::AstNode value) {
  exists(Ast::Call c, Ast::AstNode buffer | buffer = bufferOf(c) |
    scope = scopeOf(buffer) and
    name = variableName(buffer) and
    value = branchOf(c.getArgs(0))
  )
}

/** Holds if `e` is a value put into HTML, by a paste or by an append. */
predicate putIntoHtml(Ast::AstNode e) {
  exists(Ast::StringInterpolation s | looksLikeHtml(s) and e = pastedAt(s, _))
  or
  exists(Ast::AstNode scope, string name, Ast::AstNode value |
    appended(scope, name, value) and
    exists(Ast::AstNode html | appended(scope, name, html) and looksLikeHtml(html))
  |
    e = pastedAt(value, _)
    or
    e = value and
    not e instanceof Ast::StringInterpolation and
    not e instanceof Ast::StringLiteral and
    not e instanceof Ast::Nop and
    not isFixedValue(e)
  )
}

/** Holds if `e` is a value escaped for HTML where it is put. */
predicate isEscaped(Ast::AstNode e) {
  isCallOn(e, "HTML", "escape")
  or
  exists(Ast::Call c | c = e |
    not exists(c.getObj()) and c.getName() = ["escape", "escape_html", "html_escape"]
  )
}

from Ast::AstNode e, Location l
where
  putIntoHtml(e) and
  not e instanceof Ast::Path and
  not isEscaped(e) and
  l = e.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, scopeName(e) as scope,
  describe(e) as pasted
order by file, line, pasted
