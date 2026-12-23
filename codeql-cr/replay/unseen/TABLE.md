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
