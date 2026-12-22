/**
 * Classes over crystal.dbscheme: files, locations and top-level defs
 * (slice 2), and calls with their arguments and interpolations (demo).
 * The syntax tree is in Ast.qll, and comes with this file: after
 * `import Crystal`, `Ast::Def` is a method and `Ast::Call` a call node.
 */

import Ast as Ast

class File extends @file {
  /** Gets the absolute path of this file, as the extractor recorded it. */
  string getAbsolutePath() { files(this, result) }

  /** Gets the path below the database's source root. */
  string getRelativePath() {
    exists(string root |
      sourceLocationPrefix(root) and
      result = this.getAbsolutePath().suffix(root.length() + 1)
    )
  }

  string toString() { result = this.getAbsolutePath() }
}

class Location extends @location_default {
  File getFile() { locations_default(this, result, _, _, _, _) }

  int getStartLine() { locations_default(this, _, result, _, _, _) }

  int getStartColumn() { locations_default(this, _, _, result, _, _) }

  int getEndLine() { locations_default(this, _, _, _, result, _) }

  int getEndColumn() { locations_default(this, _, _, _, _, result) }

  string toString() {
    result = this.getFile().getAbsolutePath() + ":" + this.getStartLine()
  }

  predicate hasLocationInfo(
    string filepath, int startline, int startcolumn, int endline, int endcolumn
  ) {
    exists(File f |
      locations_default(this, f, startline, startcolumn, endline, endcolumn) and
      filepath = f.getAbsolutePath()
    )
  }
}

/** A `def` directly in a file's body, bare or under a visibility modifier. */
class TopLevelDef extends @top_level_def {
  string getName() { top_level_defs(this, result, _) }

  Location getLocation() { top_level_defs(this, _, result) }

  string toString() { result = "def " + this.getName() }
}

/** A file the extractor could not parse, with the parser's message. */
class ParseError extends @diagnostic {
  ParseError() { diagnostics(this, _, "parse-error", _, _, _) }

  string getMessage() { diagnostics(this, _, _, result, _, _) }

  Location getLocation() { diagnostics(this, _, _, _, _, result) }

  string toString() { result = this.getMessage() }
}

/**
 * Macro code the extractor parsed and did not read: the body of a
 * `{% if %}`, `{% for %}` or `{% verbatim %}` block (`isBlock`), or of a
 * `macro` definition. No call or assignment written inside it is in the
 * tables the queries read, so a query that reports nothing here has not
 * looked. One row for each outermost piece.
 */
class UnreadMacroCode extends @diagnostic {
  UnreadMacroCode() {
    diagnostics(this, _, ["macro-block-not-read", "macro-definition-not-read"], _, _, _)
  }

  predicate isBlock() { diagnostics(this, _, "macro-block-not-read", _, _, _) }

  Location getLocation() { diagnostics(this, _, _, _, _, result) }

  /** Gets the number of lines from the first to the last of it. */
  int getLines() {
    result = this.getLocation().getEndLine() - this.getLocation().getStartLine() + 1
  }

  string toString() { diagnostics(this, _, _, result, _, _) }
}

/** A method call, matched by name only: nothing says which def it reaches. */
class Call extends @call {
  string getName() { calls(this, result, _, _, _, _) }

  /** Gets the receiver's source text, or "" for a call with none. */
  string getReceiver() { calls(this, _, result, _, _, _) }

  /** Gets the innermost enclosing def (`A::B.m`, `A::B#m`), class or module. */
  string getScope() { calls(this, _, _, _, result, _) }

  Location getLocation() { calls(this, _, _, _, _, result) }

  Arg getArg(int i) { call_args(result, this, i, _, _, _) }

  string toString() { result = this.getReceiver() + "." + this.getName() }
}

/** A positional argument of a call. */
class Arg extends @call_arg {
  string getText() { call_args(this, _, _, _, result, _) }

  predicate isStringLiteral() { call_args(this, _, _, 0, _, _) }

  Interpolation getInterpolation() { arg_interpolation(this, result) }

  string toString() { result = this.getText() }
}

/** A string with `#{...}` in it. */
class Interpolation extends @interpolation {
  /** Gets the source of an expression pasted into this string. */
  string getAnExpression() { interpolation_parts(this, _, 1, result) }

  /** Gets an expression pasted in without `Process.quote` around it. */
  string getAnUnquotedExpression() {
    result = this.getAnExpression() and not result.matches("Process.quote(%")
  }

  string toString() { result = "\"...#{...}...\"" }
}
