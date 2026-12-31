require "burl-md"
require "./burl-recipe/pattern"
require "./burl-recipe/places"
require "./burl-recipe/fields"
require "./burl-recipe/ir"
require "./burl-recipe/sets"
require "./burl-recipe/lexer"
require "./burl-recipe/steps"
require "./burl-recipe/attach"
require "./burl-recipe/parser"
require "./burl-recipe/fix"
require "./burl-recipe/empty_clause"
require "./burl-recipe/signature"
require "./burl-recipe/filter_tail"
require "./burl-recipe/shape_read"
require "./burl-recipe/braces"
require "./burl-recipe/filled"
require "./burl-recipe/query"
require "./burl-recipe/find"
require "./burl-recipe/rows_from"
require "./burl-recipe/remembered"
require "./burl-recipe/task_sets"
require "./burl-recipe/stdlib"
require "./burl-recipe/vocabulary"
require "./burl-recipe/graph"
require "./burl-recipe/schedule"
require "./burl-recipe/schedule_rule"
require "./burl-recipe/trigger"
require "./burl-recipe/trigger_numbers"
require "./burl-recipe/trigger_limits"
require "./burl-recipe/linter"
require "./burl-recipe/calls"
require "./burl-recipe/names"
require "./burl-recipe/unused"
require "./burl-recipe/accept"
require "./burl-recipe/effects"
require "./burl-recipe/clause"
require "./burl-recipe/clause_check"
require "./burl-recipe/expectations"
require "./burl-recipe/examples"
require "./burl-recipe/run"
require "./burl-recipe/run_names"
require "./burl-recipe/run_first"
require "./burl-recipe/fences"

# burl's recipe language (ADR-0064). A recipe note is a module of
# blocks -- `Recipe:`, `Verb:`, `Background:` and `Example:` -- whose
# steps pass named data sets from one to the next:
#
# ```
# Recipe: File home tasks
#   Tasks of [[Inbox]] with status "open" as inbox
#   Tasks of inbox not in [[Filed]] as fresh
#   File fresh into [[Today]]
# ```
#
# This shard reads, checks and runs that text, and stores nothing. It
# reaches the notebook only through an interface the backend implements,
# and `nix/arch/layering-check.sh` holds it to naming no burl module.
module BurlRecipe
  VERSION = "0.1.0"
end

require "./burl-recipe/ir_write"
require "./burl-recipe/ir_text"
