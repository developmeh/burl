# Fixtures for `mask.awk` (lane-mutmask)

One file per mechanism of the shared mask, each shaped like a line at
e2962e7c where `sites.awk` and `mutate.awk` used to disagree.
`selftest-gate.sh` asserts each file's exact sites, that every site
applies, and that each gives a different tree. `.txt`, not `.cr`, so no
Crystal tool reads them as source.
