# File path joined from a value with no check

A part after the first of `File.join`, `Path.new` or `Path[...]`, or a value pasted into a path with `/` in it, that the method never tests, when the path is then used by a call on `File`, `Dir` or `FileUtils` that opens, reads, writes, lists, moves or removes it. The path is followed as the library's local flow follows a value: through locals and calls inside the method. A path that is built and never used that way is not an alert.

## Recommendation

Check the part before the path is used: keep only its file name (`File.basename`), refuse a part with `/` or `..` in it, or check that the joined path stays under the base directory.

## Limits

This is a review heuristic. It reads how the code is written, matching calls by name, and knows no types. An alert marks a place to read; it shows no source of the value and does not say the value can come from outside the program.

The extractor reads each file with the Crystal compiler's parser, before any macro is expanded. Code that a macro writes is not seen, and a macro body or a `{% %}` block is text, not code, to this query.
