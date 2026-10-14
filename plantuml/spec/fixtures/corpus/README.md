# The drawn-share corpus

A fixed set of 914 sequence diagrams over which `spec/drawn_share_spec.cr` counts, per output (svg, utxt, pdf, png), how many the shard draws and how many it refuses (plan 318, lane-puml-metric 1b). The spec prints its numbers as `drawn share:` lines in plantuml-spec's log.

- `cNNNN.puml`: one diagram each. `c0001`-`c0910` are every distinct `Given the diagram:` source in `features/*.feature`, in file order. `c0911`-`c0914` are `docs/design/sequences/*.puml`.
- `sources.tsv`: where each one came from, as a feature file and line.
- `manifest.tsv`: the same, plus the verdict of 1.2026.3 (the flake's oracle) on `-tsvg -pipe`: `drawn`, `refused` (exit 200) or `error`.

**It is written once and committed.** `tools/corpus/gen.cr` writes the files and `tools/corpus/oracle.sh` writes the manifest (hand-run; the second starts a JVM per diagram through the heavy slot). A feature edited later does not move the corpus, so the share moves only when the shard does. Regenerate it only on purpose, and say so where the number is quoted.

**Why it is fair, and to what.** The feature sources were written from the reference implementation, a few per rule, before the renderer existed. None was kept because the shard draws it. So the share weighs each grammar rule about equally. It says how much of the grammar is drawn, not how often real diagrams hit a gap. The four design diagrams are the one sample of real use. burl-ff's fuzz (generated toward edge cases) and `spec/txt/*.puml` (kept because text art draws them) are deliberately not in it. A diagram the oracle refuses is left out of the share's denominator and counted on its own line, because refusing it is correct.
