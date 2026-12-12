# muta-cr -- reverse coverage for Crystal (prove a test ASSERTS a line,
# not merely that it executed it). Built in burl, extractable: it never
# imports burl's code (checks.muta-cr-no-burl). See burl.burl note 142.
#
# This is the library CORE. It wires three components that operate on a
# target described only by paths/config (Muta::Project):
#
#   Muta::Coverage  -- kcov line->spec map for PIT-style test selection;
#                      a macro-body line with no coverage is UNKNOWN, not
#                      uncovered.
#   Muta::Schemata  -- one compile, env-switched mutants; stillborn mutants
#                      are FILTERED (isolation typecheck) and reported as
#                      their own category.
#   Muta::Oracle    -- killed/survived by the FAILING-EXAMPLE IDENTITY SET
#                      vs a baseline, split assertion vs exception.
#
# The fourth component, Muta::Aspect, is INJECTED into a target's spec
# suite (require "muta/aspect") rather than linked here -- it reopens
# Crystal's Spec matcher structs and only makes sense under `require
# "spec"`. Its pure classifier is available here without that dependency.
require "./muta/project"
require "./muta/coverage"
require "./muta/schemata"
require "./muta/oracle"
require "./muta/sites"
require "./muta/aspect/classifier"
require "./muta/cli"
require "./muta/gate"
require "./muta/runner"

module Muta
  VERSION = "0.1.0"
end
