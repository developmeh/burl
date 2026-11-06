# Step 5: break pass, check, merge, release

**Skip this step if** no lane has handed over a sha.

## 1. The lane's handover

A lane hands over when its unit is done: red first (each new test seen
failing before the fix), a mutant per guarded arm (break the source, watch
the named example go red, restore it), **one** full check of its own
squashed tree through the build slot, and a squash to one commit on the
branch point. It sends the sha, the tree hash, the check's own verdict
line and counts, and what it deliberately left undone.

Read the verdict off the log file yourself:

- the check's own exit line, never a pipe's or a task notification's;
- no `No space left` in the log;
- the log's tree is the tree handed over:
  `git rev-parse <sha>^{tree}`.

## 2. The break pass

Send the sha to the support seat (step 3) and ask it to try to break it.
Wait for a verdict per finding. A finding goes back to the **same lane
session**, which still holds the context; the fixed sha gets another
break pass on the findings.

## 3. The merge recipe

Only after a clean break pass and a green check of the exact tree:

```
git checkout <main>
git merge --no-ff <squashed sha> -m "Merge lane-<name>: <what a person can now do> (<plan>, <unit>)"
git rev-parse HEAD^{tree}        # must equal the verified tree
```

- **The squash leaves the tree byte-identical** to the one the check
  verified. If the main branch moved since, the merge tree differs from
  the lane's: then the verified tree is the **combined** one, and it needs
  one check of its own. Two lanes on one base: merge both locally, check
  the combined tree once.
- **One full check at a time, machine-wide:**
  `BURL_BUILD_KIND=check ~/.claude/burl-buildslot.sh <check> > log 2>&1`.
  It waits for the check lock, and nothing heavy runs beside it.
- **Never push a pending verdict.** Gate the push on the check's own
  verdict line in its log, not a grep that also matches a failure:

  ```
  grep -q '<the exit-0 verdict line>' log && git push
  ```

- Trailers that close tickets go in the message's last paragraph with no
  blank line above them; check `git log -1 --format='%(trailers)'`.
- Record the slice as merged (with the sha) in the plan's Status, and
  tell the lane and the support seat.

## 4. A release

Cut it with the project's release recipe, last, from a merged and checked
main branch. Ask the owner once more before pushing the tag whether this
commit is still the release, unless they have said to go ahead.

1. **Prebuild and cache whatever CI will pull** (build inputs, toolchains,
   the release artifacts' dependencies) before tagging, so the release
   jobs fetch rather than build.
2. **Write the release notes**, including anything the release ships
   without: a check skipped, a mutation baseline not refreshed. That goes
   in the notes, where a reader sees it, never only in a flag.
3. **Push the main branch first, then the tag in a push of its own.** In
   one push, a CI service can run a single job for the branch that skips
   every step and run no job for the tag at all (measured on sourcehut
   builds, 2026-11-06).
4. **Read every CI step's status.** Each step must show as run and
   passed, not skipped: a green job whose steps were skipped is not a
   release.
5. **Read the tag message back** (`git tag -l --format='%(contents)' <tag>`)
   against the notes file.
6. **Verify the artifacts**: checksums, signatures, and an installer run
   with a scratch `HOME`, scratch `XDG_*` folders and a scratch `PREFIX`,
   so it can neither read nor write the real ones.

Tell the owner when a release changes the notebook's server: every
session's `burl-mcp` is then cycled (`references/burl-notebook.md`).

Next: `steps/06-end-a-session.md`.
