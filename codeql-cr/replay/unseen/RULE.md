# Replays of fixes nobody had looked at: how the pairs are chosen

Written 2026-12-23, before any pair below was looked at. It measures the queries as they are at `fd5663b5`. No query, model or names pack changes while this set is run, whatever comes out.

## Terms

A **pair** is one published flaw: the code before its fix and the code at its fix. A pair is **unseen** when nobody working on this pack had read its fix or its code before this rule was committed.

## Categories, in the order they are done

1. A01, path traversal (CWE-22).
2. A03, SQL injection (CWE-89).
3. A03, command injection (CWE-78).
4. A10, request forgery (CWE-918).
5. A07, certificate checking turned off (CWE-295).
6. A02, weak hashing of secrets (CWE-327, 328).

The order is what gets done first if the unit is cut short. Every other OWASP 2021 category gets one row, "nothing looks for this" or, where a table query touches it, what that query is and that it was not measured here.

## Source 1: advisories of Crystal projects

- **Where from:** the security advisories each of these repositories has published on GitHub, and NVD's records that name one of them: kemalcr/kemal, crystal-lang/crystal, owasp-noir/noir, cloudamqp/lavinmq, getmango/Mango, vitobotta/hetzner-k3s, iv-org/invidious.
- **Dates:** everything published up to 2026-12-23.
- **Eligible:** all of them. None is left out for its subject. Each is a row.
- **Category:** by the advisory's CWE numbers against OWASP's 2021 lists. An advisory with no number in any of them is listed under "no category".
- **Already seen:** Kemal's advisories were replayed on 2026-12-21. They are listed with that result and are not counted as unseen.

## Source 2: ports from other languages

- **Where from:** GitHub's reviewed advisory database, ecosystem `rubygems`. Where that gives fewer than five for a category, `pip`, then `npm`, each in the same order.
- **Dates:** published from 2020-01-01 to 2026-12-23.
- **Order:** newest published first.
- **Eligible,** read from the advisory's summary, description and reference links alone:
  1. it has the category's CWE number;
  2. its text says that a remote party who sends input to a running program controls the value, or for CWE-295, 327 and 328, that the program itself checks or hashes wrongly;
  3. it links a fix commit or pull request, or names a first patched version of a public repository;
  4. its identifier and its repository are not named in any CodeQL note of this notebook;
  5. no earlier pair in the list is from the same repository.
- **How many:** the first five eligible in each category. Every advisory passed over is listed with the rule line that passed it over.
- **No swapping.** A chosen pair stays. One that cannot be used stays in the table with the reason.

## The port

- The two sides are written in Crystal by a fresh agent that is given the advisory and the original fix, and that does not read `codeql-cr` or any note about the queries.
- It keeps the original's shape: where the value enters, the calls it goes through, how many files, and what the fix changes. Where Crystal has no such thing, it says so.
- A program that takes requests is written with Kemal or `HTTP::Server`, whichever the original is closer to.
- Both sides must type-check, on the desk. Only type and syntax errors are corrected after that.

## Predictions and counting

- For each pair, before it runs, a commit states: the query that should report, the file and line of the flaw, and whether the fixed side should be silent.
- **Found at the flaw:** a query reports the flaw's line before the fix.
- **A report on any other line does not count.** It is noted.
- **Still reported at the fix:** counted against the query.
- **Cannot see:** the code does not extract, the flaw lies in something the extractor does not read (a macro, a template, another language), or no query claims its kind. These rows are counted.
- **Every chosen pair is in the table.** No percentage is given for a category with fewer than five usable pairs.

## Added before the first pair was looked at (security-coordinator, 2026-12-23)

- **The porter names the flaw's line.** The agent that writes the Crystal marks, in its own hand-over, the file and line of the flaw and what the fix changes. The prediction takes that line.
- **What a port measures,** to stand at the head of the table: whether a query sees that shape of flaw, written in Crystal by somebody who did not know the query. It is not the project's code. Rows from source 1, real Crystal code, are shown apart from rows from source 2 and never added together with them.
- **Order within the unit:** all of source 1 first, then source 2 by category in the order above. If the unit is cut short, the table says where it stopped, and a category with no pair run is "not measured", not empty.
- **Invidious:** its 2018 referer fixes are one row under A01, open redirect, "nothing looks for this".
