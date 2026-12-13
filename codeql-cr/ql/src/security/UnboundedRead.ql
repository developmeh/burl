/**
 * @name A read with no size limit
 * @description A read that takes all there is: `gets_to_end` on any
 *              receiver, `IO.copy` with no limit, `JSON.parse` or
 *              `from_json` handed a body or a file's whole text, or an
 *              `HTTP::Client` request with no block, which reads the whole
 *              answer. A read is passed over when its method names a limit
 *              anywhere: a constant, local, call or named argument whose
 *              name has `max`, `limit` or `cap` as a word, or `IO::Sized`.
 *              Syntax only: whether the limit bounds this read is not
 *              known, a read on a value from another method is not
 *              followed, and a client request written on an object is not
 *              seen.
 * @kind table
 * @id crystal/security/unbounded-read
 */

import Crystal
import SecuritySyntax

/** Holds if `c` reads all its source has, with no limit in the call: `how` names the way, `from_` what is read. */
predicate wholeRead(Ast::Call c, string how, Ast::AstNode from_) {
  c.getName() = "gets_to_end" and how = "gets_to_end" and from_ = c.getObj()
  or
  isCallOn(c, "IO", "copy") and
  count(c.getArgs(_)) = 2 and
  how = "IO.copy with no limit" and
  from_ = c.getArgs(0)
  or
  (
    isCallOn(c, "JSON", "parse") and how = "JSON.parse of a whole body or file"
    or
    c.getName() = "from_json" and how = "from_json of a whole body or file"
  ) and
  from_ = c.getArgs(0) and
  readsWholeText(from_)
  or
  exists(string verb |
    verb = ["get", "post", "put", "patch", "delete", "head", "options", "exec"] and
    isCallOn(c, "HTTP::Client", verb) and
    not exists(c.getBlock()) and
    how = "HTTP::Client." + verb + " with no block" and
    from_ = c.getArgs(0)
  )
}

/** Holds if `e` is written as a call that gives back a whole body or file: `x.body`, `x.body_io`, `File.read(...)`. */
predicate readsWholeText(Ast::AstNode e) {
  e.(Ast::Call).getName() = ["body", "body?", "body_io", "body_io?"]
  or
  isCallOn(e, "File", "read")
}

/** Holds if `name`, split at `_`, has `max`, `limit` or `cap` as a word, in any case. */
bindingset[name]
predicate isLimitName(string name) {
  name.toLowerCase().regexpMatch("(.*_)?(max|maximum|limit|limits|cap|caps)(_.*)?")
}

/**
 * Holds if the method `d` names a limit anywhere in it: a constant, local,
 * instance variable, call or named argument named by `isLimitName`, or
 * `IO::Sized`. Whether it bounds any read is not looked at.
 */
predicate namesALimit(Ast::Def d) {
  exists(Ast::AstNode n | enclosingDef(n) = d |
    isLimitName(n.(Ast::Path).getNames(_)) or
    isLimitName(n.(Ast::Var).getName()) or
    isLimitName(n.(Ast::InstanceVar).getName().suffix(1)) or
    isLimitName(n.(Ast::Call).getName()) or
    isLimitName(n.(Ast::NamedArgument).getName()) or
    pathName(n) = "IO::Sized"
  )
}

from Ast::Call c, string how, Ast::AstNode from_, Location l
where
  wholeRead(c, how, from_) and
  not namesALimit(enclosingDef(c)) and
  l = c.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, scopeName(c) as scope, how,
  describe(from_) as read_from
order by file, line, how
