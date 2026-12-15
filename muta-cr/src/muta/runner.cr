# Muta::Runner -- builds and runs one mutant at a time, and scores it.
#
# Every guard here returns a value or refuses; none warns. A run's whole
# output is a results file, and every way this loop has gone wrong gave
# fewer survivors with exit 0: an unrestored tree, a shared compiler
# cache, a suite that never ran. So each guard has a case under
# spec/runner that watches it fire, and spec/runner/mutants.tsv removes
# each guard in turn and names the case that must go red.
require "./project"
require "./oracle"
require "./sites"
require "./gate/results"
require "./runner/refusal"
require "./runner/cache"
require "./runner/tree"
require "./runner/entry"
require "./runner/supervise"
require "./runner/suite_text"
require "./runner/outcome"
require "./runner/streaks"
require "./runner/toolchain"
require "./runner/affine"
require "./runner/sites_file"
require "./runner/reap"
require "./runner/lock"
require "./runner/disk"
require "./runner/progress"
require "./runner/run"
require "./runner/cli"
