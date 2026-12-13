/**
 * @name A value pasted into HTML without escaping
 * @description A string with a value pasted into it whose written text
 *              holds the start of an HTML tag (`<` or `</` and the name
 *              of an HTML element, or `<!`), where the pasted value is not
 *              `HTML.escape(...)` or a call with no receiver named
 *              `escape`, `escape_html` or `html_escape`. A pasted literal
 *              or constant is passed over, as text the source fixes.
 *              Syntax only: a value escaped on an earlier line is still a
 *              row, a number pasted in is a row, a placeholder that shares
 *              an element's name (`<time>`) is read as a tag, and HTML
 *              built without `#{...}` (`<<`, `String.build`) is not seen.
 * @kind table
 * @id crystal/security/unescaped-html
 */

import Crystal
import SecuritySyntax

/**
 * Holds if `s`'s written text holds the start of an HTML tag: `<` or `</`
 * and the name of an HTML element, or `<!`. A placeholder such as `<path>`
 * in a usage line is not one.
 */
predicate looksLikeHtml(Ast::StringInterpolation s) {
  s.getExpressions(_)
      .(Ast::StringLiteral)
      .getValue()
      .regexpMatch("(?is).*<(!|/?(a|abbr|article|aside|b|blockquote|body|br|button|caption|code|col|dd|details|div|dl|dt|em|figure|footer|form|h[1-6]|head|header|hr|html|i|img|input|kbd|label|li|link|main|mark|meta|nav|ol|option|p|pre|q|s|script|section|select|small|span|strong|style|sub|summary|sup|svg|table|tbody|td|template|textarea|tfoot|th|thead|time|title|tr|u|ul)\\b).*")
}

/** Holds if `e` is a value escaped for HTML where it is pasted. */
predicate isEscaped(Ast::AstNode e) {
  isCallOn(e, "HTML", "escape")
  or
  exists(Ast::Call c | c = e |
    not exists(c.getObj()) and c.getName() = ["escape", "escape_html", "html_escape"]
  )
}

from Ast::StringInterpolation s, Ast::AstNode e, Location l
where
  looksLikeHtml(s) and
  e = pastedAt(s, _) and
  not e instanceof Ast::Path and
  not isEscaped(e) and
  l = e.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, scopeName(s) as scope,
  describe(e) as pasted
order by file, line, pasted
