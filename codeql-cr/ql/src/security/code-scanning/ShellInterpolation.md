# Shell-out built by interpolation

A value pasted into the command or an argument of backticks, `system`, or `Process.run`, `.new` or `.exec`, unless it goes through `Process.quote`.

## Recommendation

Pass the command and its arguments as a list, with no shell, or quote each value with `Process.quote`.

## Limits

This is a review heuristic. It reads how the code is written, matching calls by name, and knows no types. An alert marks a place to read; it shows no source of the value and does not say the value can come from outside the program.

The extractor reads each file with the Crystal compiler's parser, before any macro is expanded. This query reads only the code as written: a macro body or a `{% %}` block is text, not code, to it, and code that a macro writes is not seen, even in a database made with the `crystal.expansions` extractor option.
