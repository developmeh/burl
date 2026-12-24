# codeql-cr: CodeQL queries for Crystal

An extractor that lets the CodeQL CLI make a database of a Crystal
project, and queries over that database. It is for people who want to try
CodeQL on Crystal or to make these queries better. It is not a scanner to
rely on: a run with no alerts says very little.

## How well it does

Its eight alert queries were run against 29 flaws they had never been run
on, and **found 5**. The other 24 were missed. A 30th flaw could not be
written in Crystal.

The 29 are not real Crystal code. Each is a published flaw of a Ruby or
Python project, rewritten in Crystal without sight of the
queries. They show whether a query sees that shape of flaw, and no more.

| Kind of flaw | Tried | Found |
| --- | --- | --- |
| Path traversal | 5 | 1 |
| SQL injection | 5 | 0 |
| Command injection (one more could not be written) | 4 | 1 |
| Request forgery | 5 | 0 |
| Certificate checking turned off | 5 | 2 |
| Weak hash of a secret | 5 | 1 |

Three fixed versions were still reported: two of the five found, and one
of the missed.

Real Crystal flaws are a smaller and worse sample. No query here claims
the kind of any published advisory of a Crystal project that had not been
read beforehand, so none of those was run. Eight advisories of Kemal that
had been read were run, and none was caught.

### Why the 24 were missed

These are the reasons predicted before the run, with the number of flaws
under each. None was traced afterwards.

- 6: the value passes through another object or sits in an instance
  variable.
- 6: the dangerous call is one no query knows, such as an ORM's `order`
  and `where`.
- 3: the place the value comes in is one no query knows, such as a socket
  read or another server's response.
- 8: the flaw has a shape no query reads, such as a boolean option or a
  cipher mode.
- 1: a query stops following a value where it is joined into a path.

`replay/unseen/TABLE.md` has every pair, `RULE.md` how they were chosen,
and `PREDICTIONS.md` what was expected of each.

## What it cannot read

- **Templates.** Only `.cr` files are extracted, so nothing in an `.ecr`
  file is seen.
- **HTML built by appending** is read in part. `UnescapedHtml` lists a value
  appended with `<<` to a string that an HTML tag is also appended to in the
  same method. HTML joined with `+` or `join`, and a method that appends
  values and no tag, are not seen. It is a table of places to read, not an
  alert.
- **Code written by macros,** unless it is loaded first with the tool in
  `expanded/`. The security queries do not read it either way.
- **Types.** A call is matched by its name. Nothing resolves which method
  it reaches.
- **A file with a syntax error.** The whole file is left out.

## Run it

You need x86-64 Linux, Nix with flakes, and Git. The CodeQL CLI is not
part of this repository. `nix develop` fetches it, under GitHub's own
terms: read the CLI's `LICENSE.md`, which says what code you may analyze
with it, before you run it on code that is not open source.

```sh
nix develop
nix build .#codeql-cr-pack --out-link result-pack
pack="$(readlink -f result-pack)"

codeql database create crystal-db --language=crystal \
  --search-path="$pack" --source-root=path/to/project/src

codeql database analyze crystal-db ql/src/security/measured.qls \
  --search-path="$pack" --additional-packs=ql \
  --format=sarif-latest --output=results.sarif
```

`measured.qls` is the eight alert queries the score above is about. The
other files in `ql/src/security/` give tables of places to read, and each
one's header says what a row means. A Kemal application also needs the
names in `kemal-names/`; its README has the two options to add.

`demo/app` is a small program with flaws planted on purpose, to try the
commands on.

## Where it comes from

This repository is a copy of the `codeql-cr` folder of
[burl](https://github.com/developmeh/burl), written by a script there.
The commit message names the burl commit it was copied from. Some
comments name `just` recipes, files or measurements of burl that are not
in this copy.

`CONTRIBUTING.md` says what help is wanted and how a change gets in.

## License

MIT, in `LICENSE`. The extractor program also contains the Crystal
compiler's parser, which is under the Apache License 2.0.
