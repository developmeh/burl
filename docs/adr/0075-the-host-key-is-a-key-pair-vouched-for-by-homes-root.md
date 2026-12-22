# 0075. The host key is a key pair, vouched for by home's root

## Status

**Proposed** (2026-12-21, sec-hostkey; plan 2622, HK6f). Supersedes ADR-0034 section 10, "Host authentication: a fingerprint, with a symmetric key behind it". Records decisions Paul made on plan 2622 between 2026-12-13 and 2026-12-20. Read at master `55bdf479`.

**Accepted 2026-12-21** (Paul, plan 2622): the guide, man page, CONTRIBUTING and ADR changes of HK6f are approved as written, and this record with them.

**Amended 2026-12-22** (Paul, plan 2622): section 7, the connection is encrypted. Section 3 names a fourth place where the statement is made, and sections 5 and 6 say what section 7 changes in them. **Accepted 2026-12-22** (burl-coordinator, on Paul's rulings in REVIEWs 2858, 2906 and 2916, after security-coordinator's read).

## Context and Problem Statement

This record covers how a phone or a desk knows that the computer answering at an address is the computer it paired with, or pulled from before. It is for anyone changing `serve/`, the phone's pairing, the router's pairing, or the files burl keeps in its config folder.

Until this change, a computer that served proved itself with one shared secret. ADR-0034 section 10 chose it because Crystal's standard library had no Ed25519 binding: home kept 32 secret bytes in `serve_host_key`, handed them to every asker that typed its code, and signed each reply with an HMAC under them. An asker pinned the SHA256 fingerprint of those bytes and checked the HMAC.

That shared secret is the problem. Every machine that has pulled from a computer once holds its key, and can answer as that computer to every other phone and desk. So can any machine on the network that read one exchange. A phone that paired with a computer had no way to tell that computer from a machine that once pulled from it.

## Decision Drivers

- Paul, on 2617: the host key becomes a real key pair, home's root signs it, replies are signed, and older homes and askers keep working on the old key for a while.
- Paul, on 2617: a newer burl pairs only with a home that has the new key.
- No notebook format change. The host key, the pins and a phone's pairing record are machine state, kept outside the `.burl`, as section 10 kept them, because a secret in a file is a secret every copy carries.
- Everyone else is offline (Product guidance): an asker checks home's key with only what home sent in the same meeting.

## Considered Options

- Keep the shared key and add TLS. Rejected for now: TLS answers reading the transfer, which stays on the backlog, and does not by itself say which computer a person paired with. Amended 2026-12-22: see section 7.
- A key pair with no statement: the asker pins the public half on first use. Rejected: a pin made by code is still trust on first use, and a pairing would add nothing to it.
- A key pair, vouched for by a statement signed with home's root key, the key that already signs home's half of a pairing. Chosen.

## Decision Outcome

### 1. Each computer has an Ed25519 key pair

A computer that serves keeps an Ed25519 key pair in `serve_host_key_ed25519` in its config folder, mode 0600, beside `serve_host_key`. It is made on the first serve and read back after. One pair serves every notebook on that computer: the Serve panel, `burl-backend serve` and the router. `GET /host` carries the public half; the secret half never leaves the file.

Its fingerprint is spelled `v2:` and 43 base64 characters, so it can never be read as an old `SHA256:` fingerprint. Once a computer offers a pair, burl shows this fingerprint wherever it shows a computer's: the Serve panel, Pull and Send, the command line and the "On this network" list (Paul, question 4).

### 2. Every reply is signed

A reply to a request that carries a nonce is signed by the key pair over the nonce, the method, the path as home received it, the status, and the SHA-256 the reply declares for its body. That covers the large replies (a notebook, a fork, a sync tree) without hashing them twice, since the asker already checks the body against the declared digest. An asker at a computer that offers a pair refuses a reply whose signature is missing or wrong, and says "<home> did not answer as itself. Nothing was sent or fetched." (Paul, HK3).

### 3. Home's root signs a statement for its key pair

The statement reads: this root serves with this key pair, made at this time. It is signed with home's root key, the key in `identity.json` that signs home's notebooks, as a pairing half is signed. It is kept in the config folder, one `serve_host_statement_...` file per root, and served on `GET /host` and `/pair`.

It is made in four places, never at Start, so a key that asks for every signature is not asked when serving begins:

- the Serve panel's **Sign this computer's key** button;
- `burl-backend sign-key FILE`, on a computer with no window;
- `burl-backend router sign-key`, for the notebooks a router serves, since the router holds no key;
- an accepted pairing, after home's half, when no statement is held yet.

Made-at is a time, not a count: a new statement is later than the one before, so a home that loses its config folder is not turned away for it.

### 4. What an asker keeps, and when it moves

An asker keeps the key pair it met beside its old pin, in `known_host_keys` on a desk and in the pairing record on a phone. It keeps one entry per computer under a root, because one person may serve from two computers with the same key (Paul, question 6). An entry moves to another key pair only on a statement by its root made no earlier.

A computer met only by code has no root behind its pin. When it updates and shows a key pair for the first time, and its old key still matches, the asker keeps the new key as on a first meeting and says "<home> has a new key, kept now." (Paul, question 5, and HK4's second sentence).

When a root's key is ended in a notebook, everything that root vouched for is dropped, and a pairing under it stops with "<home>'s key was ended in this notebook. Sync is stopped; pair again with a new key." (Paul, HK4).

### 5. An updated asker stops at a computer that offers no key pair

- Pairing stops before anything is asked: "Update burl on <home>, then pair again." (Paul, question 4).
- A paired Pull, Send or Sync stops: "Update burl on <home>, then sync again. Nothing was sent or fetched." (Paul, question 1).
- A first meeting by code stops before anything is pinned: "Update burl on <computer>, then pull again.", "... then send again." and, on the phone, "... then add it again." (Paul, questions 2 and 4). An address pinned before goes on with its old key until the old key ends. Amended 2026-12-22: it stops too, since such a computer cannot answer on the encrypted connection, and it is named by its address.
- When home accepts but its statement does not name the machine that answered, the wait ends at once: "Pairing stopped. Nothing was kept here." over "<home> approved it, but the machine at this address is not one <home> signed for." (Paul, question 4).

### 6. The old key ends in the release after 1.84.0

Until then, a computer keeps `serve_host_key`, still hands it to older askers and still answers their requests, so a phone or desk that has not updated keeps working (Paul, question 3). After that release, home stops sending it and askers stop accepting it. burl never deletes the file.

Section 7 is that release. Where an asker keeps only a computer's old key, it can no longer compare it. A person who types a code there, or opens that computer's import link, meets the computer as at first: the new key replaces the old one, and burl says "<home> has a new key, kept now."

### 7. The connection between two burls is encrypted (amended 2026-12-22)

The options above set encryption aside because it "does not by itself say which computer a person paired with". The key pair of section 1 now does that for a computer already met, so the two are used together (Paul, plan 2622, 2026-12-22).

- An updated burl encrypts everything it sends to another burl: a pull, a send, a sync, a pairing and a typed code. There are two exceptions. A web server is one, below. The other is a question that carries nothing: when no encrypted connection comes about, burl asks unencrypted whether an older burl answers there, only to choose between "update burl" and "no answer".
- The computer that serves proves, in the handshake, that it holds the key pair of section 1. The asker takes the key from there, never from a header or a body, and compares it with the one it kept before it sends anything. With a code or an import link it stops when they differ, and has sent nothing.
- A paired asker sends no code. When the key differs from the one it kept, it asks one signed question to learn whether home's root signed the new key. That question carries its root's fingerprint and a signature that is good only at the key that answered, and no notebook text, name or code. It goes on when the root signed the new key later than the one kept, and stops otherwise.
- An asker that has not updated is told to update: "Your burl is too old for <home>. Update it, then try again." A code or link that came unencrypted is used up.
- When a person types a code for a computer they never met, there is no kept key to compare. The connection is encrypted, and the code does not prove which computer answered.
- An import link names the key of the computer that made it, and the pull stops when another answers. The link does not say who made it.
- A browser cannot check burl's key, so the page it opens stays unencrypted. Its sign-in works only from the address it was made at, and a code typed there works once.
- At an `https://` address a web server ends the connection. Pull, Send and Pair in the Serve panel, **Add a person**, the phone and each command that asks another computer say so before anything is sent, for example: "The web server at <address> can read and change what passes, the code included." With no key kept it adds that burl cannot check the computer behind it, and with a pairing it leaves out the code. On the phone, Sync inside a paired notebook shows no address, so there the line stands on the notebook's card and in Change home's address; that sync carries the pairing's signature and no code. An import link never names one. burl keeps no key from there, and stops when a key it already keeps differs. The computer that serves takes such a request unencrypted only from its own loopback address, decided by the connection's address and never by a header (Paul, REVIEW 2916: "One on the same computer that serves"). A signature made for one road is not good on the other.
- A computer whose key is not signed says so: "This computer's key is not signed yet. Phones and computers cannot pair, and paired ones cannot sync, until it is." It is signed in one of the places of section 3.

### Consequences

- Good: a machine that once pulled from a computer can no longer answer as it to a phone or desk that paired with that computer and has met its key pair.
- Good: no notebook format step, and nothing in a `.burl` changes.
- Bad: the update order matters. A computer that serves must be updated before its phones and desks, or they stop until it is; the release notes say so first.
- Bad: until the old key ends, an asker that has not updated is as exposed as before. Amended 2026-12-22: with section 7 that time is over at a computer that has updated, which gives such an asker nothing.
- Bad: one person's key on two computers trusts both. A key pair taken with a stolen config folder stays trusted until that person's key is ended, which ends it on every computer that uses it (Paul, question 6).
- Good: a sync, a pairing and a typed code between two updated burls are encrypted (section 7).
- Bad: a web server on another computer in front of burl no longer serves other burls, and an updated burl exchanges nothing with one that has not updated.
- Bad: a port forwarder or a container on the computer that serves can make other computers' requests arrive from its loopback address. One that says it was asked at an `https://` address is then taken unencrypted. It still needs a code or a paired device's signature, as every request did in 1.84.
- Bad: behind a web server every browser has the same address, so there a sign-in is not tied to the browser's own.
- Neutral: the page a browser opens is not encrypted.

## References

- **ADR-0034 section 10.** [0034](0034-a-burl-serves-a-snapshot-and-relatedness-is-a-shared-root.md), "### 10."; superseded by this record.
- **Plan D and the pairing rule.** Note 2617, Paul's two answers, 2026-12-13.
- **The host-key plan.** Note 2622, "PLAN -- the host key becomes a key pair"; slices HK1 to HK7.
- **Question 6.** Note 2622, answered 2026-12-19: one statement for each computer.
- **Question 5.** Note 2622, answered 2026-12-19: a code-only pin meets the new key as a first meeting.
- **Question 1.** Note 2622, answered 2026-12-19: a paired asker stops at a home with no key pair.
- **Question 2.** Note 2622, answered 2026-12-20: a first meeting by code stops.
- **Question 3.** Note 2622, answered 2026-12-20: until the release after 1.84.
- **Question 4.** Note 2622 (first part) and FRAMES -- HK6 2746 (second part), 2026-12-20.
- **HK2's and HK3's sentences.** Note 2622, answered 2026-12-19.
- **HK4's ended-key sentence.** Note 2622, answered 2026-12-19.
- **Sign button.** FRAME 2731, FRAMES 2738, PLAN -- SIGNBTN 2740.
- **Files.** `backend/src/burl/serve/host_key_pair.cr`, `host_statement.cr`, `known_host_keys.cr`, `client_new_key.cr`.
