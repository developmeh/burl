# SQL built by interpolation

A call that runs SQL (a crystal-db method such as `exec` or `query_all` on a receiver, or any call given a string that starts with an SQL keyword in capitals) is given a string with an expression pasted into it with `#{...}`.

A pasted value that is text the source fixes is passed over: a string literal, a heredoc with nothing pasted into it, a constant every assignment of which is such text (also one built only from such constants), `+` of two such, an `if`, `unless` or `case` whose every branch is one, and a local, not a parameter, every write of which in its method is one. A number is passed over too: a number literal, `to_i` and the other calls that give back a number or a Bool (`size`, `count`, ...), a cast to a number type, a parameter restricted to a number type (`limit : Int32`, `own : Int64?`) that its method never gives another value, a local declared with one (`ms : Int32 = ...`), a constant assigned only number literals, arithmetic on these, and `to_s` of one. A constant defined in a file outside the database, such as a backend constant read from ui/src, is not known to be a number. Copies of one piece of fixed text joined with a fixed separator are fixed text too: `Array.new(ids.size, "?").join(", ")`, or `xs.map { "?" }.join(", ")` whose block gives the same fixed text for every element. A call with no receiver, or on `self`, to a method of the same file is fixed text when every def of that name in the database gives back only fixed text, at its end and at every `return`. A def that a macro writes is not seen, so it is not counted among them. Otherwise what a method gives back is never taken as fixed, except a name quoted by `quote_identifier` (or another name the extensible predicate `sqlIdentifierQuote` adds), which is taken as safe to paste. So is a local, not a parameter, that its method assigns only such a quoted name. A constant is matched by its last name.

There is one alert per call. Its message lists each pasted expression and says whether it sits where SQL expects a name (an identifier: after `FROM`, `JOIN`, `INTO`, `UPDATE`, `TABLE`, `INDEX`, `VIEW`, `EXISTS`, `COLUMN` or `SET`, right after a `.`, or inside a quote) or a value.

## Recommendation

Pass a value as a placeholder argument (`?`) instead of pasting it. A name cannot be a placeholder: take it from a fixed set, or quote it as an identifier.

## Limits

This is a review heuristic. It reads how the code is written, matching calls by name, and knows no types. An alert marks a place to read; it shows no source of the value and does not say the value can come from outside the program.

The extractor reads each file with the Crystal compiler's parser, before any macro is expanded. This query reads only the code as written: a macro body or a `{% %}` block is text, not code, to it, and code that a macro writes is not seen, even in a database made with the `crystal.expansions` extractor option.
