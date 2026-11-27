# 0059. A link belongs to one notebook, and a notebook has an id for links and nothing else

## Status

**Accepted — 2026-11-22**, by Paul (*"adr is approved"*, relayed by burl-coordinator), after he read its consequences: every pairing made so far is made again once, and the format moves from 36 to 37, with home upgraded first and the phone straight after. Drafted 2026-11-21 by burl-router (lane-router) against master `d908bf82`. Paul ruled the two decisions this record carries: D12 (a link home signs belongs to one notebook) and D13 (the notebook gets an id minted once and stored in the file), both on REVIEW 1633, 2026-11-21. This record is for whoever builds plan 1629's slice ROUTER-LINK, for burl-droidkey (the Android side reads and writes the notebook too, and keeps a pairing per notebook, plan 1507 F2), and for anyone who upgrades burl after it merges, because it moves the notebook's format version.

The Android section (7) is burl-droidkey's read, taken from what it sent.

## Context and Problem Statement

A link between two machines is two signed halves, one each way, stored in the notebook's `cross_signatures` table. What a half signs is `Identity::Link.statement(signer, signed)`: the tag `"burl cross-signature v1"`, the signer's fingerprint and the fingerprint it vouches for (`identity_link.cr:58-63`). **It names no notebook.** So a half is a fact about two machines, and a notebook that holds the two rows admits the machine, whichever notebook the rows were written in.

That was harmless while one machine served one notebook. It is not once a router serves several, and it is not harmless today either: a drain (`Import.union_identity!`) unions every identity table "and verifies nothing", and a fork copies home's `cross_signatures` into the fork so its reader can verify without home (`fork.cr:459-472`). Copying A's two link rows into notebook B on the same home root makes the same machine's signed request to B pass. `backend/spec/link_scope_spec.cr` (red on master, commit `2b48b306` on lane-router-link) shows it: the phone is admitted with 200 where the one 401 is expected.

D12 is Paul's answer: a link belongs to one notebook, so the signed statement names it, and a copied row is useless in another notebook. That needs something to name. [ADR-0034](0034-a-burl-serves-a-snapshot-and-relatedness-is-a-shared-root.md) §2 has no identifier a copy or fork keeps: relatedness is derived from shared Merkle roots, "nothing a file asserts about itself", and roots can be pruned. D13 is Paul's answer to that: mint an id once, store it in the file, and amend §2 to say the id is for links only.

What is measured, read off master `d908bf82`:

- The statement is built or checked at seven places: `identity_link.cr:89` (verify a stored half), `:218` (sign this machine's half), `serve/host_pair.cr:241` and `:244` (home checks the asker's half and signs its own), `:333` (home checks a half sent to `/pair`), and `serve/client_pair.cr:38` and `:75` (the asking machine signs its half and checks home's).
- The format version is 36 (`Migrate::CURRENT_VERSION`, `migrate.cr:300`); the last migration step is `to_v36`.
- A newer-than-this-build notebook opens read-only: the write guard is built on the live schema, not the number (ADR-0025, `schema_knowledge.cr`): any table this build's `schema.sql` does not declare makes every write refuse. The router refuses to serve a notebook in another format before opening it, because opening migrates it (`Migrate.no_migrate_refusal`).
- A fork is a new `.burl` built by `Database.create`; it takes home's notes, guidance and identity rows by explicit copies (`fork.cr:353-384`, `:455-478`). A cp, Save As or snapshot copies the whole file.

## Decision Drivers

- A copied link row must be useless in another notebook (D12), including through a drain and a fork.
- A copy or a fork of one notebook must honour that notebook's links, so a phone's fork keeps working and Save As does not unlink anyone.
- The id decides nothing about what can merge or relate: ADR-0034 §2 stays the only rule for that.
- Every installed burl that opens the notebook, and the phone, must be able to take the change in an order a person can follow, because the migration is one-way.
- Pairing again must happen once, in plain words, and nothing silently stops working.

## Considered Options

The choice between an id, a root and a router-only refusal was Paul's (D13: an id). What is open here is how the id is stored and whether the old statement still counts.

### Where the id lives

**A. A one-row table, `notebook_identity`, outside the Merkle tree.** Minted by `Database.create` and by one new migration step, copied by `cp`, Save As and snapshots because they copy the file, copied into a fork by one explicit statement, and never written by a drain.
- Cost: a new table (so a new format version, section 3); a fork must copy it deliberately.
- Buys: the id cannot arrive by a drain (it is in no table `union_identity!` unions) or change a tree hash, so a stranger's copy cannot rewrite which notebook this is.
- Fails when: a fork forgets to copy it, which makes the fork a different notebook and its links useless there. A spec fails that (section 2).

**B. A `file_settings` row.** Settings are in the tree, travel with a drain (ADR-0057 §3, once built) and are accepted per machine.
- Cost: none new in the schema.
- Buys: nothing the table lacks.
- Fails: a drain of a copy with another id would overwrite this notebook's id, and a Merkle tree that holds the id changes the relatedness hashes ADR-0034 §2 computes. Rejected on both.

### Whether a link signed under the old statement still counts

**C. No: the v1 statement stops admitting at once, and the machine pairs again once.** (Paul's D12/D13 text: "links made so far are paired again once".)
- Cost: every existing pairing needs one Accept at home after the upgrade.
- Buys: the hole D12 closes is closed on the day of the upgrade, including for rows already copied around.
- Fails when: a person upgrades home and does not notice the phone stopped syncing; the answer must say so in words (section 4).

**D. Yes, for rows already in this file at migration time ("grandfathered"), stamped by the migration step.**
- Cost: a column or table recording which v1 rows were here at migration, and a rule that they count.
- Buys: nothing stops on upgrade.
- Fails: the migration cannot tell a row written here from a row copied here before the upgrade, and two copies of one notebook made before it each migrate separately and each grandfather the same rows, so each admits the machine. That is the D12 hole, for exactly the notebooks that have copies. Rejected.

## Decision Outcome

**Chosen: A for the id, C for the old statement.** The reasons: A is the only home that a drain cannot move and the tree does not hash; C is the only rule that does not leave the copied-row hole open for old copies, and it is what Paul ruled.

### 1. The statement

`Link.statement(signer, signed, notebook)` signs the tag `"burl cross-signature v2"`, the notebook id, the signer's fingerprint and the fingerprint it vouches for, each as an SSH wire string. The v1 tag and the v1 statement stay in the code, read only by the migration's "what to tell the person" count (section 4); nothing admits on a v1 row.

`Link.linked?` (the check behind admission, `Identity::Link` state `Linked`) verifies halves under the **notebook's own id**. A half under another id, or under v1, never verifies and, as today, neither completes a link nor blocks one: junk rows stay harmless (`identity_link.cr:24-27`).

### 2. The id: minting, copies, forks, drains

- **Minted** once: sixteen random bytes from `Random::Secure`, lowercase hex, into `notebook_identity` (one row, enforced by a `CHECK` on the key, and one page: `WITHOUT ROWID`, keyed on the singleton column, so SQLite lists no autoindex for it. Every notebook size the render goldens draw moves with the pages the schema takes, and the first shape, with a rowid and two keys, took three pages and +12.0 KB in every footer; this takes one and +4.0 KB, as Paul ruled for v36 and the coordinator for this one). By `Database.create` for a new file and by the migration step for an existing one.
- **Copied** with the file: `cp`, Save As and `publish_snapshot_to` carry it. A copy of A is A for links, as Paul's AC says: a copy or fork honours A's link and a different notebook does not.
- **Forked** deliberately: `Fork` writes home's id into the fork in the window that copies identity (`copy_identity`, `fork.cr:455`). A fork of a fork copies from its parent, so the id stays the root notebook's.
- **Never imported.** `notebook_identity` is not in `IDENTITY_DDL`, and a drain does not touch it. A copy made before the migration that minted its own id keeps it: its link rows verify there and not in home.
- **Specs, red first:** `link_scope_spec.cr` (the copied-row case, written); a fork carries its home's id; a drain leaves the receiving file's id alone; a cp carries it; and a fork that forgot the copy admits nobody.

### 3. The format version, and who must upgrade in what order

The migration step is `to_v37`: it creates `notebook_identity` and mints the id. **The version moves from 36 to 37, and the new table is structure older builds do not declare, so every burl at 36 or older opens a migrated notebook read-only** (ADR-0025's guard): it reads, it cannot save. This is the same shape as 2026-11-18, when a master `burl-mcp` migrated the live notebook from v33 to v34 and left every installed burl unable to write it; and today's 1.75 upgrade was one-way for the same reason.

So the rule is **no build at 37 opens a notebook until every other burl that opens it is at 37.** In order, **home first and the phone straight after, in one sitting** (burl-droidkey's read, which replaces my first draft's "phone first"):

1. **Stop the router service** (`systemctl --user stop burl-router`, or close the window's service). It refuses an unmigrated notebook, so it cannot be the first to open one, and it must not keep serving a file under a build that is about to be replaced.
2. **Upgrade every desktop burl from one flake input together:** `burl-ui`, `burl-mcp` (restart any long-running one, as CLAUDE.md says, so it picks up the build) and `burl-backend`. They are one package set; installing one without the others is the failure the 2026-11-18 note records.
3. **Open each notebook once in the new `burl-ui`** (or with `burl-backend` on it). That migrates it.
4. **Start the router**, and update the phone's app straight after.
5. **Accept each phone once** (section 4).

Why not the phone first, which my first draft said. A phone at 37 opens a home fork at 36 or 37 (it migrates a 36 fork itself, and mints an id of its own, which is harmless: see section 7). Its next send then carries a 37 file to a home still at 36, **and that home refuses it. Measured (LINK-0, 2026-11-22):** on scratch files, with a 36 build (`burl-backend` and `burl-mcp` built from `939d6ee0`, schema version 36) and, first, the installed 1.75.0 (schema version 35):

| What was tried | Result |
|---|---|
| a 36 copy drained into a 36 home (control) | merged |
| a copy with `notebook_identity` and `published_copies.holder` added and `user_version` 37, drained into a 36 home | **refused:** "the source's schema includes 2 objects this build does not recognise (column published_copies.holder, table notebook_identity) ... open it with a build that understands this schema" |
| the same copy with only the table, or only the column | refused, naming that one object (35 build) |
| the same copy with only `user_version` set to 37, no new structure | merged: the number refuses nothing |
| a 36 build writing a note into the file that has the new structure | refused: "this file's schema includes 2 objects this build does not recognise ... Writing could silently apply this build's rules ... Reading is unaffected" |

So it is the new structure, not the version number, and the refusal is the one ADR-0025's write guard already gives. It means two things for the order. A phone at 37 syncing to a home at 36 **fails every send, with that sentence**, until home is upgraded; and a phone at 36 holding a fork home made at 37 cannot write its answers. Home first and the phone straight after is the order that is loud for the shortest time. Caveat on the method: the "37" files were made by adding the structure with `sqlite3`, not by a real `to_v37`, which does not exist yet; they test the guard, not the migration. When LINK-1 builds the migration, its spec repeats the first two rows on a real migrated file.

What this record cannot promise: that no person opens a notebook with a v37 `burl-mcp` while a v36 `burl-ui` is still running somewhere else. Nothing can order that across machines; the release notes carry the list above, and the write guard is what keeps the file from being damaged (it reads, it does not save).

### 4. What a machine with a v1 link sees

After the upgrade, a signed request from a machine linked under v1 gets the one 401 `unlinked` (`X-Burl-Refusal: unlinked`), as any unlinked machine does. Two additions make it a sentence and not a puzzle:

- The notebook's "Admitted without a code" panel, and `burl-backend router pairs` when ROUTER-3 builds it, list a v1 half as **"linked before this version: pair again"**, counted from the v1 rows the migration found (the one place the v1 statement is still read). Nothing admits on it.
- The phone's `unlinked` message says to ask for pairing again at home; that wording is burl-droidkey's.

### 5. `GET /pair`

`GET /pair` answers home's root as today and adds `"notebook": "<id>"`. A client that sees it signs the v2 statement for that id; a client that does not (an older home) signs v1, which that older home verifies. Home checks the asker's half (`host_pair.cr:241`, `:333`) and signs its own (`:244`) under its own notebook's id; the asking side checks home's accepted half under the id it was told (`client_pair.cr:75`). A router mount answers its own notebook's id at `/n/<name>/pair`.

### 6. Who may retire a served fork: a holder on each served fork

The same migration step adds a nullable column, `holder TEXT`, to `published_copies` (`schema.sql:1248`), so there is one format move and not two. It records who a served fork was made for: the admitted signer's root fingerprint when the caller signed the request, the literal `code` when the caller was admitted by a code (header, bearer or session), and `NULL` for a fork a person made (Save As, the CLI) and for every row written before the migration.

`Fork.write!` takes the holder from `serve_fork` (`host_phone.cr`), which knows how the request was admitted. `Fork.retire!` gains the caller's holder and **refuses a retire by any other holder**: a new `Retired::NotYours` answer, with a sentence that names no other device. A `NULL` holder keeps today's rule for a served fork made before the migration (any admitted caller may retire it once it has drained), because refusing those would leave every old served fork at home for good; nothing new is written with a `NULL` holder by `serve_fork`. A person-made fork stays refused as it is (`Retired::NotServed`, by `SERVED_REASON`), holder or not.

**Why now.** Plan 1507's F5-A adds `retire=<old>&root=<copy root>` to `POST /fork`, a retire that no longer waits for a drain when the copy's root equals home's recorded base (burl-droidkey's 1643, review by burl-router). Today any admitted caller can retire any drained served fork: `published_copies` has no holder, and `serve_fork` passes the copy id straight to `Fork.retire!`. The harm is denial of sync between trusted devices (one device forgets another's base so that the other's next drain is refused as having no common root), not a leak and not data loss, so the coordinator ruled that F5-A ships without the check and it lands with this bump.

What it does not do: two callers admitted by the same code are one holder, `code`, so one of them can retire the other's fork. The code is a shared secret already (it is what `/receive` and `/fork` ask for), so the check protects signed devices from each other and from a code holder, and a code holder from nobody. Specs, red first: a fork made for signer A is not retired by signer B (and the control retires it as A); a fork made for a code caller is not retired by a signer, nor by a different signer; a `NULL`-holder served fork that has drained is retired by any admitted caller, as today; a person-made fork is refused for any holder.

**Amended 2026-11-22 (LINK-1b, found by burl-droidkey on a real phone).** A phone pulls its first fork with the code, so that fork's holder is `code`, and then syncs signed, so its own key is the holder of every later fork. Its retire of the first fork would be `NotYours` for good, one orphan per notebook it adds. burl-coordinator ruled: a signed retire of a fork whose holder is `code` is accepted when the root it sends is the base home recorded for that fork (`consumed_root || fork_root`). The phone proves it holds exactly that copy, and a code holder could have been anyone with the code. A fork held by a key stays that key's, and a signed caller of a code fork with no root or the wrong one is still `NotYours`. The sequence is specced as it really runs (a code pull, then a signed retire), with the controls above.

### 7. Android (burl-droidkey's read, 2026-11-21, off `d908bf82`; nothing was run on a phone)

- **Signing.** Only the engine changes. `client_pair.cr` signs `Link.statement(me.fingerprint, home.fingerprint)` (`pair_request`, about `:38`) and checks home's half (about `:75`), both in Crystal. On the phone the signer is `Identity::DeviceSigner`, which hands those bytes over JNI to `PhoneKey.sign` (Ed25519 in the Keystore, no prehash) and checks the result against the raw key. The Keystore signs whatever bytes it is given, so a v2 statement needs no Kotlin change.
- **The pairing record, per (home, notebook id).** Today the phone keeps one `paired.json` per notebook directory (home fingerprint, home public key, host fingerprint, address, since), and a twin with the same address reuses it. After ROUTER-LINK it is an app-level store keyed by (home fingerprint, notebook id), such as `files/pairings/<home-fp-hex>-<id>.json`, with a `notebook` field; a notebook's directory names the record it uses, and the address is not the key. **The id comes from `GET /pair`'s `notebook` at pairing time, home's word, which its accepted half then signs, and not from the copy's own `notebook_identity`:** a phone that migrated a 36 fork minted an id of its own. A notebook with the same id on another router path (ROUTER-6) is the same notebook for links and reuses the record.
- **F2 = A (Paul's ruling, 1639).** Remove deletes the copy and keeps the record. A re-add pulls with the code, asks `GET /pair` with it, reads the id, finds the kept (home, id) record and reuses it: no pair request, no Accept.
- **A kept pairing for a notebook home no longer serves.** The phone keeps the record in all three cases and shows them apart: a `404` at the notebook's path reads "<home> no longer serves this notebook" (act: add a fresh copy, or Remove; new wording, and its frame is still to be drawn); `401 unlinked` reads B3's "Not paired with <home>", then Pair again; `403 stopped` reads k8's stopped banner. Home keeps listing the phone until a person presses Stop or Remove link there (F2's stated cost).
- **Pruning is never automatic.** A kept record costs a few hundred bytes, and pruning it brings back the Accept that F2 was ruled to remove. "This phone"'s key screen gets a list of kept pairings, each with a Forget action: a new frame, so it waits for wireframes and is **not part of ROUTER-LINK's build**.
- **The v1 case (section 4).** A record with no `notebook` field is a v1 pairing. When it gets `401 unlinked` the banner reads "<home> was updated and asks each device to pair once more", then Pair again. Wording is burl-droidkey's, chosen on whether the record has the field.
- **`GET /pair`'s `notebook`** (section 5): the phone signs v2 for that id when it is present, and v1 when it is not, and stores what it used in the record's `notebook` field (absent means v1). A new phone against an old home keeps working, and re-pairs as v2 after home upgrades, prompted by the banner above.
- **Not read:** the engine's `notebook_identity` code itself (it is not written yet).

**A request from the phone's side that is mine to build:** the router's `404` for a notebook that is not attached, paused or missing should carry `X-Burl-Refusal: not-served`, so the phone does not have to tell it from any other bare 404 by its status. It names no notebook, as today's body does not. ROUTER-LINK builds it in `Hosts#call`, with a spec.

## Consequences

- A copied link row is useless in another notebook, through a drain and a fork, and `link_scope_spec.cr` goes green.
- Every pairing made so far is made again once. The migration counts them so the person is told.
- The notebook format moves to 37, and the upgrade order in section 3 becomes part of the release notes.
- ADR-0034 §2 gets one sentence, in the same slice: the notebook id is for links only and never decides what can merge or relate.
- The id makes a copy and its original the same notebook for links. That is wanted; it also means a link given to one is honoured by a copy made later, and ending a key is per file (plan 411's F4b: a signed record that travels with every copy, so a copy sent back cannot bring the key back; plan 1629's ROUTER-8 removed a link instead, and a copy sent back restored it).
- A served fork records its holder, and a retire by another holder is refused (section 6). `published_copies` gains a column in the same step, so older builds read the notebook as they do for the new table: read-only.
- Two copies made before the migration are different notebooks to links: each is paired separately. Paul's D13 text says so.

## Not decided here

- The notebook id in a `.sql` dump: a dump replays into a blank file, which mints its own. Whether a dump should carry its notebook's id is a question for the dump format's owner.
- Whether the router window's per-notebook panel shows the id. It is not a thing a person needs; left out.
