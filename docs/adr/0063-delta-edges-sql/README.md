# The measurements behind ADR-0063

Plain SQL for stock `sqlite3`, run on a read-only `.backup` copy of a
notebook. Nothing here opens the notebook itself or needs a burl build.
Every step but 0 writes only to scratch databases beside the copy.

```sh
sqlite3 -readonly path/to/notebook.burl ".backup copy.burl"
sqlite3 copy.burl ".read m0-append.sql"                                  # step 0
sqlite3 an.db "attach 'file:copy.burl?mode=ro' as c" ".read m1-chains.sql"  # step 1
sqlite3 an.db ".read m2-deltas.sql"                                      # step 2
sqlite3 an.db ".read m3-ops.sql" ".read m6-replay.sql"                   # steps 3 and 6
for spec in chain:1 chain:8 chain:32 chain:128 star:8 star:32 star:128; do
  m=${spec%:*}; n=${spec#*:}; rm -f s.db
  sed "s/@N@/$n/g; s/@MODE@/$m/g" m4-scheme.sql > run.sql
  sqlite3 s.db "attach 'an.db' as a" "attach 'file:copy.burl?mode=ro' as c" ".read run.sql"
done                                                                      # step 4
for C in 16 64; do
  rm -f s.db; sed "s/@C@/$C/g" m5-chunks.sql > run.sql
  sqlite3 s.db "attach 'an.db' as a" "attach 'file:copy.burl?mode=ro' as c" ".read run.sql"
done                                                                      # step 5
for N in 8 32 128; do
  sed "s/@N@/$N/g; s/@ROOTS@/mr.kind IN ('live','pin','history')/" m7-retained.sql > run.sql
  sqlite3 an.db "attach 'file:copy.burl?mode=ro' as c" ".read run.sql"
done                                                                      # step 7
```

| step | file | what it prints |
|---|---|---|
| 0 | `m0-append.sql` | the edge rows one append to note 1357 writes today, per list; bytes per edge row; the live tree's edges |
| 1 | `m1-chains.sql` | builds `ver` (every object with edges, its note, its place in that note's chain) and `e` (every edge, integer-keyed) |
| 2 | `m2-deltas.sql` | the op count of every chain delta |
| 3 | `m3-ops.sql` | the ops themselves, for a `pairs` table (included by steps 4 and 6) |
| 4 | `m4-scheme.sql` | one keyframe scheme built and weighed: `mode, N, full rows, op rows, base rows, integer-keyed bytes, BLOB-keyed bytes, worst rows read, worst read / list length, most lists read, worst version's rows and length, note 1357's worst rows and lists` |
| 5 | `m5-chunks.sql` | content-defined chunked lists built and weighed: `C, chunk rows, list rows, integer-keyed bytes, BLOB-keyed bytes, worst rows read, most chunks read, mean rows a version of note 1357 writes, mean rows any version writes` |
| 6 | `m6-replay.sql` | every chain delta replayed against its base and compared with the stored list, then the same comparison against a corrupted replay, which must report a wrong position |
| 7 | `m7-retained.sql` | for one root set, the versions a chain keeps alive that today's collector frees: `N, reachable today, extra versions, their body bytes, their edge rows in the delta layout, removed children kept, their body bytes` |

The note 1357 stable id (`01a1e7ae19bc78788f9daf161d2fb952`) is written
into steps 4 and 5; on another notebook those two columns read null.
Bytes are `dbstat` page sizes after a `VACUUM` of the scratch database,
the way a compacted file packs its b-trees; step 4 at N = 1 is the
control that reproduces the copy's own `object_edges`.

Steps 8-10 were added on 2026-11-28 against a 1.17 GB copy. They read
step 4's output, so run step 4 for each N first and keep its `s.db` as
`s<N>.db`:

```sh
python3 -I m8-readtime.py copy.burl s128.db 128   # step 8
python3 -I m9-trees.py    copy.burl s128.db 128   # step 9 (m8-readtime.py beside it)
sqlite3 -readonly s128.db ".read m10-rules.sql"   # step 10 (an.db and copy.burl beside it)
```

| step | file | what it prints |
|---|---|---|
| 8 | `m8-readtime.py` | a cold resolver over the delta layout, every result checked against the copy's full list; p50, p99 and max read time against today's for random versions, every version of note 1357, root versions and the live tree |
| 9 | `m9-trees.py` | the same for whole trees at the oldest, middle and newest checkpoint (what checkout and revert read) |
| 10 | `m10-rules.sql` | the writer rules' cost at N = 128: root rows as deltas against full lists, deltas whose `object_edges` count equals their list length, deltas whose base has another tag |
