# Replays of unseen fixes: the table

Chosen by `RULE.md`. Queries as at `fd5663b5`. The commits were rewritten after the run, for wording; their dates are those of the originals.

**No advisory of a Crystal project that nobody had seen falls in a category we have a query for.**

The ports are flaws where the advisory says a sender's input reaches the value in the program itself. Flaws of a library that need a caller to pass the input were passed over, each listed in `PICKS.md`, and this table says nothing about those.

A row from source 2 is a **port**: it measures whether a query sees that shape of flaw, written in Crystal by somebody who did not know the query. It is not the project's code. Source 1 is real Crystal code. The two are never added together.

## Source 1: advisories of Crystal projects

Gathered 2026-12-23. Categories are by CWE against OWASP 2021's lists (OWASP/Top10, `2021/docs/en`). **None of the advisories nobody had seen is of a kind a query here claims** (path traversal, SQL, command, request forgery, certificate checking, weak hash), so no run was made for them: each is "cannot see, no query claims its kind". That is read off the queries' weakness tags, not measured.

| Project | Advisory | CWE | OWASP 2021 | Outcome |
|---|---|---|---|---|
| crystal | GHSA-5425-p3gq-r48v | 787 | no category | cannot see |
| crystal | GHSA-jgv7-2p84-pm39 | 140 | no category | cannot see |
| crystal | GHSA-6q3x-6xhw-wfxp | 20, 197 | A03 | cannot see |
| crystal | GHSA-j97w-qwpv-7cfv | none | no category | cannot see |
| crystal | GHSA-7jw4-6xx8-g2r9 | none | no category | cannot see |
| crystal | GHSA-c267-9cqj-hv9f | 843 | no category | cannot see |
| crystal | GHSA-fj8w-2r88-5v7w | 674 | no category | cannot see |
| crystal | GHSA-jfq5-c3x6-w7jj | 400 | no category | cannot see |
| crystal | GHSA-gmv7-hhm8-cxj5 | 776 | A05 | cannot see |
| crystal | GHSA-wqh5-7w63-pm68 | none | no category | cannot see |
| noir | GHSA-gvqj-2xmf-q2c4 | 59 | A01 | cannot see: a link on disk |
| noir | GHSA-cx55-m3g7-hjh8 | 426, 427 | A08 | cannot see |
| noir | GHSA-44w3-8xc2-vjv9 | 1427 | no category | cannot see |
| noir | GHSA-7w4p-q52q-q22f | 829 | A08 | cannot see |
| lavinmq | GHSA-6fp5-mxcf-9xqm | 290, 798 | A07 | cannot see |
| lavinmq | GHSA-r2mh-8vq6-qf7m (CVE-2026-25768) | 862 (NVD) | A01 | cannot see |
| lavinmq | GHSA-wh37-6vrr-r9wg (CVE-2026-25767) | 863 (NVD) | A01 | cannot see |
| Mango | GHSA-pg73-2855-jh9f | 79 | A03 | not measured: the table query `UnescapedHtml` touches this kind |
| hetzner-k3s | GHSA-q798-rmjc-2gvv | 522 | A04 | cannot see |
| Invidious | CVE-2026-57946 (NVD only) | 862 | A01 | cannot see |
| Invidious | CVE-2026-58447 (NVD only) | 639 | A01 | cannot see |
| Invidious | 2018 referer fixes (no advisory) | 601 | A01 | nothing looks for open redirect |

Seen before the rule was written, listed and not counted:

- Kemal, 8 advisories (GHSA-x97g-6h7h-q9w6, 89xc-29wg-6mm5, 7p4p-3hg2-qqmg, jf9q-62h3-924j, 2x8p-5jvx-v7jw, gh6r-8qm8-7mrh, gvhf-4v24-f8r5, 58m7-922v-7wgh): replayed 2026-12-22, none caught.
- Invidious CVE-2026-141315 (918): its fix was read on 2026-12-21 and used to shape the request forgery query.

## Source 2: ports

Run 2026-12-23, all 58 trees, none failed. Each tree was run with the shipped pack alone and with Kemal's names added; the two gave the same answers at every flaw line.

**30 pairs chosen, 29 ported. Found at the flaw: 5. Missed: 24. Cannot see: 1.** These are the five the predictions named, and no other.

### By category

"Still reported" means a query reports the statement the flaw became, on the fixed code.

| OWASP 2021 | Kind | Pairs | Cannot see | Found at the flaw | Missed | Still reported at the fix |
|---|---|---|---|---|---|---|
| A01 | path traversal | 5 | 0 | 1 | 4 | 1 (P3, a pair counted as missed) |
| A03 | SQL injection | 5 | 0 | 0 | 5 | 0 |
| A03 | command injection | 5 | 1 | 1 | 3 | 1 (C5) |
| A10 | request forgery | 5 | 0 | 0 | 5 | 0 |
| A07 | certificate checking off | 5 | 0 | 2 | 3 | 1 (T5) |
| A02 | weak hash of a secret | 5 | 0 | 1 | 4 | 0 |

No percentage is given: each row is five pairs or fewer, chosen by one rule from one advisory database.

### By pair

The line is the porter's, under `src/`. "Elsewhere" lists alert reports on the code before the fix at other lines; they do not count. "Not counted" at the fix: a report there counts neither for nor against the query.

| # | Flaw line | Before | At the fix | Elsewhere, before |
|---|---|---|---|---|
| P1 | rack/directory.cr:57 | missed | silent | |
| P2 | guard/livereload/websocket.cr:29 | **found**, RemoteTaint | silent | |
| P3 | yard/server/static_caching.cr:15 | missed | **reported**, RemoteTaint | RemoteTaint and UncheckedPathJoin on the join, line 11; path joins in `commands/` |
| P4 | fluent/plugin/out_file.cr:50 | missed | silent | |
| P5 | controllers/view_components_system_test_controller.cr:26 | missed | silent | |
| Q1 | controllers/admin/organization_controller.cr:21 | missed | silent | |
| Q2 | models/cvt_model.cr:65 | missed | silent | |
| Q3 | controllers/api/v2/host_bootc_images_controller.cr:57 | missed | not counted: no fixed version to compare with | |
| Q4 | arjdbc/jdbc/adapter.cr:48 | missed | silent | |
| Q5 | models/paper_trail_version.cr:17 | missed | silent | SqlInterpolation at three other statements |
| C1 | rubyipmi.cr:83 | missed | silent | ShellInterpolation at line 91, on both sides |
| C2 | no port | cannot see | - | |
| C3 | app/services/foreman/renderer/scope/macros/transpilers.cr:8 | missed | not counted: no fixed version to compare with | LocalTaint on a settings read |
| C4 | logstash/outputs/zabbix.cr:69 | missed | silent | LocalTaint on the program's own input |
| C5 | puppet/indirector/file_bucket_file/file.cr:15 | **found**, ShellInterpolation | **reported** | UncheckedPathJoin at line 93 |
| S1 | oauth/consumer.cr:121 | missed | silent | |
| S2 | carrierwave/downloader/base.cr:13 | missed | silent | UncheckedPathJoin in the cache |
| S3 | async_upnp_client/client_factory.cr:51 | missed | silent | |
| S4 | potato/web_proxy.cr:135 | missed | silent | |
| S5 | core/utils.cr:200 | missed | silent | TlsValidationOff and UncheckedPathJoin in other files |
| T1 | css_parser/parser.cr:310 | **found**, TlsValidationOff | silent | |
| T2 | app/models/foreman_kubevirt/kubevirt.cr:81 | missed | silent | |
| T3 | fog/kubevirt/compute/compute.cr:74 | missed | silent | |
| T4 | openssl/ssl.cr:11 | missed | silent | |
| T5 | elastic_apm/transport/connection.cr:120 | **found**, TlsValidationOff | **reported** | |
| H1 | aws-sdk-s3/encryptionV2/default_cipher_provider.cr:15 | missed | silent | |
| H2 | action_dispatch/cookies.cr:59 | missed | silent | |
| H3 | motioneye/config.cr:60 | **found**, WeakSecretHash | silent | WeakSecretHash at four lines of `handlers/base.cr` |
| H4 | mlflow/data/digest_utils.cr:61 | missed | not counted: no fixed version to compare with | LocalTaint on the program's own input |
| H5 | streamlit/runtime/caching/hashing.cr:171 | missed | silent | LocalTaint on the program's own input |

Table queries, which count for nothing, list the flaw line of P2 (LocalTaint, UnboundedRead) and of C5 (ShellInterpolation), and no other.

Of the misses at a sink, Q1, Q3 and Q5 are an ORM's `order` and `where`, S2 is `OpenURI`, and S4 and S5 are Python's `requests` and `aiohttp` written as stand-ins: Crystal has none of these. Corrected after the run (2026-12-23): a names pack cannot add a dangerous call today, so answering them takes a change to the library in `ql/lib` for a real Crystal library of the same kind.

### The misses by cause

A work list, not a diagnosis: each cause is the reason the prediction gave before the run, and none was traced afterwards. Each pair is under one cause; some have a second.

| Cause | Pairs |
|---|---|
| The value crosses objects or sits in an instance variable | P1 (its sink, `Dir.each_child`, is also unknown), P5, Q2, C1, C3, C4 |
| The sink is not one a query knows | Q1, Q3, Q5, S2, S4, S5 |
| The source is not one a query knows (a socket read, a response, a device's answer) | P4, S1 (its line is also no known sink), S3 (likewise) |
| A shape no query reads (a boolean or an option, a default in a table, a cipher mode, a key derivation, data with no secret name, data left out, a hand-written substitution) | T2, T3, T4, H1, H2, H4, H5, Q4 |
| Taint stops at a path join | P3 |

### Reported on the fixed code

| Pair | What the fix does | What the query would need to go silent |
|---|---|---|
| C5 | the request handler deletes the caller's `bucket_path` before anything reads it; the command line is unchanged | to know where the pasted value comes from and see it removed on the way; `ShellInterpolation` follows no value |
| T5 | still starts from an insecure context, then sets the check from configuration | to read the `verify_mode` set after the context is made |
| P3 | refuses a `..` segment in a helper before it joins | to read that test, and the helper's `nil`, as making the path safe |

### Predictions that were wrong

One: P3 was predicted silent at the fix. The fixed code refuses `..` before it joins, and RemoteTaint reports the read all the same.

## Every other category

Nothing here was measured. What a table query touches is read from what it looks for; the table queries carry no weakness tags.

| OWASP 2021 | Outcome |
|---|---|
| A01, other than path traversal (missing checks, open redirect) | nothing looks for this; `LooseFileMode` lists file modes, not measured |
| A02, other than a weak hash of a secret | `SecretCompare` lists plain comparisons of secrets, not measured |
| A03, other than SQL and command (cross-site scripting and the rest) | `UnescapedHtml` lists unescaped HTML, not measured |
| A04 insecure design | `UnboundedRead`, `SizeFromWire`, `WorkBeforeAdmission` list resource limits, not measured |
| A05 misconfiguration | `Listeners` lists listening addresses, not measured |
| A06 vulnerable components | nothing looks for this |
| A07, other than certificate checking (sign-in, sessions) | `RescueAdmits`, `VerdictDropped` list lost verdicts, not measured |
| A08 integrity failures | nothing looks for this |
| A09 logging and monitoring | `SecretPrinted` lists secrets printed, not measured |
