/**
 * Macros: where they are in the code as written, and what the compiler
 * expanded them to (plan 2459, slice 9).
 *
 * The two halves of this file know different things, and a query should
 * say which half it reads.
 *
 * The first half reads the parser's tree and nothing else, so it holds
 * for every database. It knows where a macro is defined, where macro
 * language is written outside a macro, and which calls have the name of
 * a macro. It does not know that such a call reaches the macro: a method
 * may have the same name.
 *
 * The second half reads what `codeql-cr/expanded/run.sh` recorded when
 * the compiler type-checked the program, so it holds only for a database
 * those expansions were loaded into, and it is empty for any other. It
 * knows which node was expanded, by which macro, and to what code. What
 * it has is one build of one program: a macro in a method nothing calls
 * was never expanded, and code for another system is there only when a
 * run was made for that system. `ExpansionRun` says which runs a
 * database holds.
 *
 * Expanded code is kept apart from written code. `Ast::` classes hold
 * written nodes only, so a query over `Ast::` gives the same rows with
 * and without expansions loaded. `AllAst::` classes hold both.
 */

import Crystal
import AllAst as AllAst

/*
 * From the parser alone.
 */

/** A piece of macro language: `{% if %}`, `{% for %}`, `{{ }}`, `{% verbatim %}`, or text and variables in a macro's body. */
class MacroLanguageNode extends Ast::AstNode {
  MacroLanguageNode() {
    this instanceof Ast::MacroIf or
    this instanceof Ast::MacroFor or
    this instanceof Ast::MacroExpression or
    this instanceof Ast::MacroVerbatim or
    this instanceof Ast::MacroLiteral or
    this instanceof Ast::MacroVar
  }

  /** Gets the `macro` this node is in the body of, if it is in one. */
  Ast::Macro getEnclosingMacro() { result = this.getParent+() }
}

/**
 * Macro language written outside a `macro`, which the compiler expands
 * where it stands: a `{% if flag?(:darwin) %}` around a method, a
 * `{{ @type.name }}` in a method's body. Only the outermost node is
 * one: what is inside it is expanded with it.
 */
class InlineMacro extends MacroLanguageNode {
  InlineMacro() {
    not exists(this.getEnclosingMacro()) and
    not this.getParent+() instanceof MacroLanguageNode
  }
}

/**
 * A macro the compiler calls by itself: `inherited`, `included`,
 * `extended`, `method_added` and `finished` when the thing they are
 * named for happens, and `method_missing` for a call to a method that
 * is not there.
 */
class HookMacro extends Ast::Macro {
  HookMacro() {
    this.getName() =
      ["inherited", "included", "extended", "method_added", "finished", "method_missing"]
  }
}

/**
 * Holds if `name` is a macro of `Object` or of the top level in the
 * standard library of Crystal 1.21.0: one a program calls with no
 * receiver. The standard library is not in a database, so its macros
 * are known here by name.
 */
predicate isStandardMacroName(string name) {
  name =
    [
      "getter", "getter?", "getter!", "setter", "property", "property?", "property!",
      "class_getter", "class_getter?", "class_getter!", "class_setter", "class_property",
      "class_property?", "class_property!", "record", "delegate", "forward_missing_to",
      "def_equals", "def_hash", "def_equals_and_hash", "def_clone", "p!", "pp!", "spawn"
    ]
}

/**
 * A call with the name of a macro: one defined in the database, or one
 * of `isStandardMacroName`. By name only. `spawn do ... end` is a method
 * and `spawn work(1)` the macro, and both are here. With expansions
 * loaded, `MacroExpansion.getWrittenNode()` is the calls that did reach
 * a macro.
 */
class PossibleMacroCall extends Ast::Call {
  PossibleMacroCall() {
    this.getName() = any(Ast::Macro m | not m instanceof HookMacro).getName()
    or
    not exists(this.getObj()) and isStandardMacroName(this.getName())
  }

  /** Gets a macro in the database with this call's name. */
  Ast::Macro getAPossibleTarget() {
    result.getName() = this.getName() and not result instanceof HookMacro
  }
}

/*
 * From the expansion pass.
 */

/** One run of the compiler whose expansions the database holds. */
class ExpansionRun extends @crystal_macro_expansion_run {
  /** Gets the program's entry file: `src:` and its path below the source root. */
  string getEntry() { crystal_macro_expansion_runs(this, result, _, _, _) }

  /** Gets the system the compiler was asked about, as a target triple. */
  string getTarget() { crystal_macro_expansion_runs(this, _, result, _, _) }

  /** Gets the `-D` flags of the run, with a space between two. */
  string getFlags() { crystal_macro_expansion_runs(this, _, _, result, _) }

  /** Gets the version of the Crystal that ran. */
  string getCrystalVersion() { crystal_macro_expansion_runs(this, _, _, _, result) }

  string toString() { result = this.getEntry() + " for " + this.getTarget() }
}

/**
 * One expansion: a node the compiler replaced with code a macro
 * generated. The same node expanded to the same text is one expansion,
 * however many times and in however many runs the compiler made it.
 */
class MacroExpansion extends @crystal_macro_expansion {
  /**
   * Gets what was expanded: `call` a call to a macro; `inline` macro
   * language outside a macro; `hook` one of `inherited`, `included`,
   * `extended`, `method_added`, `finished`; `method_missing`.
   */
  string getKind() {
    exists(int kind | crystal_macro_expansions(this, kind, _, _, _, _, _) |
      kind = 0 and result = "call"
      or
      kind = 1 and result = "inline"
      or
      kind = 2 and result = "hook"
      or
      kind = 3 and result = "method_missing"
    )
  }

  /** Gets the macro's name, "" for inline macro language. */
  string getMacroName() { crystal_macro_expansions(this, _, result, _, _, _, _) }

  /** Gets the class of the node that was expanded, as the compiler names it. */
  string getNodeClass() { crystal_macro_expansions(this, _, _, result, _, _, _) }

  /** Gets the code the compiler generated, as text. */
  string getText() { crystal_macro_expansions(this, _, _, _, result, _, _) }

  /** Gets the first line of the generated code that is not blank, without the space around it. */
  string getFirstLine() {
    result = this.getText().regexpCapture("(?s)\\s*([^\\n]*?)[ \\t]*(\\n.*)?", 1)
  }

  /**
   * Gets where this expansion is in the written code. For an expansion
   * of a node that is itself in generated text, it is the site of the
   * outermost expansion.
   */
  Location getSite() { crystal_macro_expansions(this, _, _, _, _, result, _) }

  /** Gets how many times the compiler made this expansion, over all runs. */
  int getTimes() { crystal_macro_expansions(this, _, _, _, _, _, result) }

  /** Gets a run the compiler made this expansion in. */
  ExpansionRun getARun() { crystal_macro_expansion_in_run(this, result) }

  /**
   * Holds if one run of a program made this expansion and another run
   * of the same program did not: code for one system only, or under a
   * flag one run set. Two programs in one database are not compared:
   * each has code the other never reaches.
   */
  predicate isInSomeRunsOnly() {
    exists(ExpansionRun made, ExpansionRun other |
      made = this.getARun() and
      other.getEntry() = made.getEntry() and
      not crystal_macro_expansion_in_run(this, other)
    )
  }

  /** Gets the expansion whose generated text this one's node is in. */
  MacroExpansion getParent() { crystal_macro_expansion_parent(this, result, _, _, _, _) }

  /** Holds if the node that was expanded is in the code as written. */
  predicate isInWrittenCode() { not exists(this.getParent()) }

  /** Gets the expansion in written code that this one came out of; itself if it is one. */
  MacroExpansion getOutermost() { result = this.getParent*() and result.isInWrittenCode() }

  /**
   * Gets the written node that was expanded, for an expansion in
   * written code: the node of the expansion's class at its site. A
   * hook's node is what set it off: the class that inherits, the
   * `include`, and for `finished` and `method_missing` the macro.
   */
  Ast::AstNode getWrittenNode() {
    this.isInWrittenCode() and
    result.getNodeClass() = this.getNodeClass() and
    exists(File file, int line, int column, int endLine, int endColumn |
      locations_default(this.getSite(), file, line, column, endLine, endColumn) and
      locations_default(result.getLocation(), file, line, column, endLine, endColumn)
    )
  }

  /** Gets the node that was expanded, in written code or in another expansion's. */
  AllAst::AstNode getNode() {
    result = this.getWrittenNode() or crystal_macro_expansion_node(this, result)
  }

  /**
   * Gets the root of the code this expansion generated. An expansion to
   * nothing has a `Nop`; one whose text did not parse has none.
   */
  AllAst::AstNode getRoot() { crystal_macro_expansion_root(this, result) }

  /** Gets a node of the code this expansion generated, not one of an expansion inside it. */
  AllAst::AstNode getANode() { crystal_expanded_node(result, this) }

  /** Gets the parser's message, for an expansion whose text this extractor could not parse. */
  string getParseError() { crystal_macro_expansion_unparsed(this, result) }

  /**
   * Gets the file the macro is defined in: an absolute path for a file
   * under the source root, and otherwise `std:` and a path in the
   * standard library, `lib:` and one in another library, or `abs:`.
   * Inline macro language has none.
   */
  string getMacroFile() { crystal_macro_expansion_macro(this, result, _, _) }

  /** Gets the line the macro's definition starts on. */
  int getMacroLine() { crystal_macro_expansion_macro(this, _, result, _) }

  /** Gets the column the macro's definition starts at. */
  int getMacroColumn() { crystal_macro_expansion_macro(this, _, _, result) }

  /** Gets the macro's definition, when it is in a file of the database. */
  Ast::Macro getMacro() {
    exists(Location l | l = result.getLocation() |
      l.getFile().getAbsolutePath() = this.getMacroFile() and
      l.getStartLine() = this.getMacroLine() and
      l.getStartColumn() = this.getMacroColumn()
    )
  }

  string toString() {
    if this.getKind() = "inline"
    then result = "inline " + this.getNodeClass()
    else result = this.getKind() + " " + this.getMacroName()
  }
}

/** Gets the expansion whose generated code `node` is in. Written code has none. */
MacroExpansion expansionOf(AllAst::AstNode node) { crystal_expanded_node(node, result) }

/**
 * Gets the written node that `node` came out of: the call, the macro
 * language or the hook's trigger in the code as written, however many
 * expansions deep `node` is.
 */
Ast::AstNode writtenOriginOf(AllAst::AstNode node) {
  result = expansionOf(node).getOutermost().getWrittenNode()
}

/**
 * A method that is nowhere in the code as written: a macro wrote it.
 * `getter name` writes one, and so does a `def` inside
 * `{% if flag?(:darwin) %}`.
 */
class ExpandedDef extends AllAst::Def {
  ExpandedDef() { this.isExpanded() }

  /** Gets the expansion whose generated code this method is in. */
  MacroExpansion getExpansion() { result = expansionOf(this) }
}
