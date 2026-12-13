# File path joined from a value with no check

A part after the first of `File.join`, `Path.new` or `Path[...]`, or a value pasted into a path with `/` in it, that the method never tests, when the path is then used by a call on `File`, `Dir` or `FileUtils` that opens, reads, writes, lists, moves or removes it. The path is followed as the library's local flow follows a value: through locals and calls inside the method. A path that is built and never used that way is not an alert.

## Recommendation

Check the part before the path is used: refuse a part that has `/` in it or is `.` or `..`, or check that the joined path stays under the base directory. A part that is a hex digest (`hexdigest`, or a slice of one, also through a local assigned only that) is passed over, and so is the process id or random text that cannot hold a `/`: `Process.pid`, `Random::Secure.hex(...)` or `Random::Secure.urlsafe_base64(...)`. `Random::Secure.base64(...)` can hold a `/`, and is not. So is a number (a number literal, `to_i`, `size` and the like, a cast to a number type, a parameter restricted to a number type that its method never gives another value, or `to_s` of one) and text the source fixes, also through a local, not a parameter, every write of which is such text or a number, or through a call with no receiver to a method of the same file every def of which gives back only such text. A `File.basename(...)` is passed over only when it is pasted between literal text on both sides, as in `".#{File.basename(path)}.lock"`: by itself a basename does not make a part safe, since the basename of `a/..` is `..`.

## Limits

This is a review heuristic. It reads how the code is written, matching calls by name, and knows no types. An alert marks a place to read; it shows no source of the value and does not say the value can come from outside the program.

The extractor reads each file with the Crystal compiler's parser, before any macro is expanded. This query reads only the code as written: a macro body or a `{% %}` block is text, not code, to it, and code that a macro writes is not seen, even in a database made with the `crystal.expansions` extractor option.
