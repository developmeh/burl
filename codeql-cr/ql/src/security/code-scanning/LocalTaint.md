# A value from outside reaches a shell, a statement or a path

A value from `ARGV`, `ENV`, `STDIN`, an HTTP request or a database row that reaches a command, the text of an SQL statement, or a part of a path, in the same method or another method of the same class or module. The alert names the kind of source that reached the place.

## Recommendation

Check or convert the value where it comes in, pass it to SQL as a placeholder, quote it for the shell, or keep only a file name from it.

## Limits

This is a review heuristic. It reads how the code is written, matching calls by name, and knows no types. The alert is at the place the value arrives; it does not show where the value came in. The table query `LocalTaint` gives that line and the locals between.

The extractor reads each file with the Crystal compiler's parser, before any macro is expanded. This query reads only the code as written: a macro body or a `{% %}` block is text, not code, to it, and code that a macro writes is not seen, even in a database made with the `crystal.expansions` extractor option.
