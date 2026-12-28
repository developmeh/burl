# Stored notebooks with accepts

One notebook for each format since 46, compressed with gzip. Each was written by a burl of that format and is kept as it was written. `accepts_survive_upgrades_spec.cr` opens a copy and checks that the accepts in it still count (ADR-0077).

**Once a release carries a format, never make its notebook again, and never edit it.** Until then, replace it if the step changes. If a check on it goes red, the change you are making would stop accepts people already made from counting.

Each notebook holds:

- For computer A: guidance accepted, a removal of guidance accepted, a recipe with a verb note accepted, a recipe accepted by typing it in the window, and a dated line typed in the window.
- For computer B: the same guidance and the same recipe accepted.

The keys and device ids of A and B are test values, written out in `spec/support/accept_keeps.cr`. No computer uses them.

| File | Made by | SHA-256 of the notebook |
|---|---|---|
| `v46.burl.gz` | `make.cr`, compiled with the source of v1.86.1 (`06427247`) on 2026-12-27 | `34dfa47134a1d1baf9a00a5763b0b2649f1235226f60d93ec8f72c25cb133110` |

## Add one for a new format

Do this in the commit that adds the format, once its step is final.

1. Write a spec that requires `./spec_helper` and `./fixtures/accepts/make`, and calls `AcceptKeeps.print(STDOUT)`. Do not commit it.
2. Run it with `just box-spec`. It prints the notebook as `FILE` lines and the values the spec pins as `PIN` lines.
3. Join the `FILE` lines, decode them from base64, and save the result here as `v<format>.burl.gz`.
4. Add a row to the table above.
5. Compare the `PIN` lines with the spec. If one differs, the old rule must stay as a reader, and the new value is a new pin.
