# A synthetic source tree for the gate's selftests (#532)

`survivors.sh` **opens the file every survivor row names** -- to find the
enclosing def, to hash the line's text, and to check the line still holds
its operator token. So a selftest needs a tree with those files in it.

The obvious move is to point it at burl's own source. That is wrong twice:

- **the check derivation's fileset would have to drag in `backend/src`
  and `ui/src`**, so a gate about `mutation/` would rebuild on every
  source change and its fileset would stop describing its subject;
- **the selftest would be about burl's code rather than about the gate.**
  A survivor row moving because somebody edited `blocks.cr` is a
  behaviour of the tree, not of the writer.

So the fixture brings its own tree: four small files whose lines are
chosen to exercise each operator, with `results-synthetic.tsv` naming
them. Tiny, self-contained, and stable under every edit to burl.

**`results-40-at-122a8889.tsv` stays** and is not replaced by this. It is
the artefact of the first complete run the tool ever made, it carries
real provenance, and the selftest still uses it for every case that does
not open a source file -- the chain checks, `fresh`, and `audit`.
