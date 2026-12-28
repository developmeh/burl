# 0077. An accept counts after every later upgrade

## Status

**Proposed** (2026-12-27, sec-hostkey; plan 2542). Records Paul's ruling of 2026-12-27. Read at master `adc02a17`.

## Context and Problem Statement

This record is for anyone who changes a notebook format, a hash, or what an accept's signature covers.

A person accepts guidance and recipes on a computer, and burl acts on what they accepted: guidance is in force, and a scheduled recipe runs. Since format 46 each accept is a row in the notebook, signed by that computer's host key. The signature covers the kind of accept, the notebook, the note, the text's hash, the computer and the time.

So an accept depends on more than its row. Change the tag of the statement, the way a text is hashed, or a column in a table rebuild, and every accept people made stops counting. Nothing is lost and nothing fails; burl only asks for all of it again.

Format 46 itself asked for every accept again, because the older rows had no signature. Paul, 2026-12-27: *"Let's stop forcing acceptance on upgrade that's done"*.

## Decision Drivers

- A person should not have to press again for a text that has not changed.
- An accept covers a text and what it does. If either changed, it is right to ask.
- The computer that upgrades a notebook is often not the one that accepted, and it does not have that computer's key.

## Considered Options

- **Sign the rows again in the format step.** Rejected: a computer can only sign for itself, so every other computer's accepts would be lost.
- **Ask again, with one press for all of it.** Rejected as the rule for upgrades. A list with one press is good for texts nobody has accepted yet.
- **Keep the old rule as a reader.** Chosen.

## Decision Outcome

**An accept that verified before an upgrade counts after it, while the text and what it does are the same.** This holds for every accept made since format 46.

If you change something an accept is made of:

1. **Keep the old rule.** Leave the old statement or hash in the code as a frozen function. A row counts if it verifies under the rule it was made with. New accepts use the new rule.
2. **A format step leaves the rows alone.** It keeps every row of every computer byte for byte: the signature, the counter, the time and the reach text as they are stored. It signs nothing.
3. **If the kind of host key changes**, keep the old public half in the config folder, to check old rows with. Never take a key from a notebook. A key that a person replaced is not an upgrade, and burl asks again.
4. **A row with no signature never counts**, whatever format the notebook has.

There are two exceptions, and Paul decides each before it ships:

- The old rule turned out to be wrong.
- The same recipe text now does more than it did when it was accepted.

### What an accept is made of

| Part | Where |
|---|---|
| The statement: its tag, the word for the kind, the fields and their order | `accept_signature.cr` |
| How a statement is signed, and the key's fingerprint | `Identity.signed_data`, `serve/host_key_pair.cr` |
| The row, as it is stored | `guidance_acceptance`, `recipe_acceptance` |
| The hash of guidance, and the mark for guidance taken away | `Merkle.serialize_guidance`, `Merkle.serialize_block`, `GuidanceWrites::REMOVED` |
| The hash of a recipe, and what it reaches | `Recipe::Acceptance#fingerprint` |
| What a dated line asks for | `Recipe::TodoLines::Parts#digest` |
| The notebook's id, the computer's id and its key file | `notebook_identity`, `device_id`, `serve_host_key_ed25519` |

A recipe's hash can change in a release that has no format step.

### How it is held

`backend/spec/accepts_survive_upgrades_spec.cr` holds the rule in two ways:

- **Stored notebooks.** `backend/spec/fixtures/accepts/` has one notebook for each format since 46, with accepts of every kind from two computers. The current build opens a copy, counts them, and leaves the rows as they were. A new format number with no stored notebook is a red example. The README there says how to make one.
- **Pinned bytes.** The statements, a signature and the hashes are written out in the spec. They catch a change that comes without a format step.

When a pin goes red, keep the old rule and add a pin for the new one. Do not change the old pin.

## Consequences

- An upgrade asks nobody to accept a text again.
- Old readers collect in the code, one for each rule that changed. Each stays as long as notebooks with such rows can exist.
- A change to a hash needs a second reader in the same commit, which makes it a larger change than it looks.
- Accepts from before format 46 are not covered. They have no signature and do not count.
