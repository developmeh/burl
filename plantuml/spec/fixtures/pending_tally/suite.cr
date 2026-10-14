# A suite of three examples for `pending_tally_spec.cr`: one that runs,
# one pending for a kind the tally names, and -- only when
# PENDING_TALLY_UNNAMED is set -- one pending for a reason no kind names,
# both declared and raised. Not a `_spec.cr`, so `crystal spec` never
# loads it into plantuml-spec itself.
require "../../pending_tally"

it("runs") { }

pending "a named kind (@unmeasured)"

if ENV["PENDING_TALLY_UNNAMED"]?
  pending "declared for a reason no kind names"
  it("raised for a reason no kind names") { pending!("a reason no kind names") }
end
