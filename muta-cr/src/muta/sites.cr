# Muta::Sites -- where a mutant can go. The compiler's own parser decides
# which bytes of a file are code, the configured macro flags decide which
# macro branches a build compiles, and operator set v1 decides which code
# tokens are sites. `Apply` edits a site through the same reading, so
# every listed site can be applied.
require "./operator_set"
require "./sites/code_mask"
require "./sites/finder"
require "./sites/apply"
require "./sites/cli"
