# todotxt

A lossless parser and writer for [todo.txt][spec], the plain-text task
format.

Zero dependencies, plain Crystal over plain records: no display, no C
library, no link step, so `crystal spec` runs it anywhere.

[spec]: https://github.com/todotxt/todo.txt

```crystal
require "todotxt"

line = Todotxt.parse_line("(A) 2026-08-01 Call Mom @phone +Family due:2026-09-01")

line.priority     # => 'A'
line.creation_date # => "2026-08-01"
line.contexts     # => ["phone"]
line.projects     # => ["Family"]
line.due          # => "2026-09-01"
line.text         # => "Call Mom @phone +Family due:2026-09-01"

line.completed("2026-08-23").to_line
# => "x 2026-08-23 2026-08-01 (A) Call Mom @phone +Family due:2026-09-01"
```

## The one property everything else follows from

    Todotxt.parse_line(s).to_line == s

Byte-identical, for **every** string — asserted over a corpus of other
people's todo.txt rather than over hand-picked examples.

todo.txt is a format many tools write. A library that silently reformats
somebody's file because it touched an unrelated line of it is worse than
one that cannot edit the file at all, so:

- **Whitespace is captured, not normalised.** Tabs, doubled spaces, an
  indent, a trailing space — real files have all of them, none of them
  mean anything, and all of them come back.
- **`+projects`, `@contexts`, `key:value` pairs and `due` are indices
  into the sentence, not fields lifted out of it.** todo.txt's own
  example, `(A) Call Mom @Phone +Family`, becomes the useless "Call Mom"
  if the tags are stripped. It also means an unknown key cannot be
  dropped: nothing here takes `rec:`, `t:` or `id:` out in the first
  place.
- **A completed task's priority is read in all three of the places real
  tools put it** — `(A)` in front, after the dates, and as `todo.sh`'s
  `pri:A` pair — and which one the file used is recorded, because the
  writer has to put it back where it found it.

## Reading is lenient; writing is not

`2026-13-45` is a well-formed todo.txt date token and not a well-formed
date. `due:tomorrow` is in files people keep. Both are preserved rather
than rejected, and `Todotxt.parse_date` is the single place with an
opinion about whether a value is a day.

Only *transitions* emit conforming output. `#completed` puts the
completion date directly after the `x` even when that means moving a
priority the line had in front, because a reader looking for a date
there would otherwise swallow it. `#reopened` is the mirror.

That split is the whole design: **round-tripping must preserve even
non-conforming input verbatim, but a transition must emit conforming
output.**

## A URL is not a `key:value` pair

By the letter of the format it is: `https://example.com` is the pair
`https` = `//example.com`. Nobody writing a URL in the middle of a task
means it as metadata, so a value beginning `//` — a URI authority — is
not reported as a pair:

```crystal
Todotxt.parse_line("Read https://example.com about it").pairs
# => {}
Todotxt.parse_line("Read https://example.com about it", Todotxt::Reading.strict).pairs
# => {"https" => "//example.com"}
```

The rule is the `//` and not the scheme, so there is no list of schemes
here: `mailto:paul@example.com` and `tel:+15551234` carry no authority
and stay pairs. `Reading` is the whole of the configuration and it is an
argument at a call site, never a setting beside the file — the bytes are
identical under either reading, and a setting that travelled with a file
would make a line mean two things. `CONFORMANCE.md` records it as the
deliberate deviation it is, with the one false positive it costs.

## Conformance

[`CONFORMANCE.md`](CONFORMANCE.md) is the checklist — every rule in the
format, what this library does about it, and the spec example that
proves it, plus what is deliberately out of scope. It is a gate rather
than prose: `conformance-check.sh` fails when a row cites an example the
suite does not have.

## Editing a line

Every edit returns a new record. The naming distinguishes the two
gestures rather than leaving it to be inferred — `#with_project` is
about *the* project (the first one, replaced in place),
`#with_project_added` is about *a* project (the set):

```crystal
line.with_priority('B')          # a real field
line.with_due("2026-10-01")      # in place if present, appended if not
line.with_project_added("burl")  # idempotent
line.with_pair("rec", "1w")      # any key:value pair; nil removes it
line.with_text("a new sentence") # the three indices rebuilt with it
```

## Running the specs

    crystal spec             # 95 examples, no display, no link step
    ./conformance-check.sh   # CONFORMANCE.md cites examples that exist
    ./doc-examples-check.sh  # every `# =>` in a doc comment is real

All three also run under nix, as `checks.todotxt-spec`,
`checks.todotxt-conformance` and `checks.todotxt-doc-examples`.

## Provenance

Pulled out of [burl](https://sr.ht/~ninjapanzer/burl), a note-taking
application, once it became clear this part of it had no burl in it at
all. It still lives in that repository as a `path:` dependency.

## License

MIT — see [LICENSE](LICENSE).
