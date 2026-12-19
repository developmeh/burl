/**
 * The names security queries match a call, a method or a type by.
 * Each is an extensible predicate: `ext/names.model.yml` gives defaults a
 * Crystal server might use, and a project adds its own names in a model
 * pack whose `extensionTargets` names `burl/crystal-all`, passed to the
 * CLI with `--model-packs`. A name a model pack adds is matched as well
 * as the defaults, not instead of them.
 */

/**
 * Holds if a method whose name starts with `prefix` handles a request
 * (WorkBeforeAdmission). Default: `handle_`.
 */
extensible predicate handlerPrefix(string prefix);

/**
 * Holds if a call named `name` admits or turns away the caller
 * (WorkBeforeAdmission). Defaults: `authenticate`, `authorize` and their
 * `!` and `?` forms.
 */
extensible predicate admissionCall(string name);

/**
 * Holds if a call named `name` answers a check, so its answer must be
 * read (VerdictDropped). Defaults: `verify?`, `verified?`, `valid?`,
 * `constant_time_compare`.
 */
extensible predicate verdictCall(string name);

/**
 * Holds if a method whose return type has `fragment` in its name answers
 * a check, as one whose name ends in `?` does (RescueAdmits). Default:
 * `Decision`.
 */
extensible predicate checkReturnType(string fragment);

/**
 * Holds if a constant whose last name is `name` answers yes to a check
 * (RescueAdmits). Defaults: `Allowed`, `Granted`.
 */
extensible predicate yesConstant(string name);

/**
 * Holds if the type whose last name is `name` makes files and directories
 * only its owner can read: a call on it, and a call inside its block, are
 * passed over (LooseFileMode). No default.
 */
extensible predicate privateFileType(string name);

/**
 * Holds if a call named `name` quotes an SQL name (a table, column or
 * schema) as an identifier, so what it gives back can be pasted into SQL
 * (SqlInterpolation, LocalTaint). Defaults: `quote_identifier`,
 * `quote_ident`.
 */
extensible predicate sqlIdentifierQuote(string name);

/**
 * Holds if `method`, called on the type whose last name is `type`, raises
 * unless its one argument is a single path component: not empty, no `/`
 * and not `.` or `..` (UncheckedPathJoin). The rule trusts the method to
 * raise and does not read it; only a name ending in `!` is taken. No
 * default (plan 2542, R3).
 */
extensible predicate pathComponentCheck(string type, string method);
