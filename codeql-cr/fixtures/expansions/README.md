# An expansion written by hand

`unparsed.jsonl` is in the form `expanded/run.sh` prints, and nothing
printed it. It is the `named plain` expansion of `ql/test/macros/program.cr`
with the text broken on purpose, so that it does not parse.

The compiler never records such an expansion for a program that
type-checks: it parsed the text itself. It can still happen when the
extractor is built with another Crystal than the one that type-checked the
program. `checks.codeql-cr-dbscheme` loads this file so that the table for
those expansions, `crystal_macro_expansion_unparsed`, is written by
something it can check.
