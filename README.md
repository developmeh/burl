# The burl.app site

This repository holds the website for [burl](https://git.sr.ht/~ninjapanzer/burl), a desktop notebook, and the script that publishes it. It is for whoever edits or publishes the site. burl's own source is on sourcehut, at the link above.

The site's pages are not written here. They are notes in burl's project notebook, and burl writes them out as HTML. `docs/` is that output, and GitHub Pages serves it.

## Publish

    ./publish.sh --push

That forks the site's notes out of the notebook, checks the fork, has burl write the pages into `docs/`, commits them and pushes. `./publish.sh` alone writes `docs/` and commits nothing, so you can open `docs/index.html` in a browser first. `./publish.sh --commit` commits without pushing.

It needs `burl-backend` 1.80.2 or newer, `sqlite3` and `jq`.

Three settings, each an environment variable:

| Variable | What it is | Default |
|---|---|---|
| `SITE_NOTEBOOK` | The notebook the site's notes are in | `~/repos/burl/burl.burl` |
| `SITE_ROOT` | The stable id of the site's top note. Its page becomes the front page | the note titled *burl* under the site plan |
| `SITE_DOMAIN` | The site's own domain. When set, `docs/CNAME` is written with it | unset |

Leave `SITE_DOMAIN` unset until the domain's DNS points at GitHub Pages. Until then the site is served at `https://developmeh.github.io/burl/`, and a `CNAME` file would send that address to a domain that does not answer yet.

## What a publish checks

The notebook the site comes from also holds plans and working notes that are not for publication. Before anything is written, `publish.sh` stops if:

- the fork holds a note that is not the site's top note or under it;
- the fork carries any guidance;
- burl wrote a different number of pages than the fork has notes.

`./publish.sh --selftest` proves the first check: it passes a fork equal to the site's notes and stops on one with an extra note.

## The front page

burl's `publish-html` writes `index.html` as a list of the notes it published. A site wants its top note there. Until `publish-html` can do that itself, `publish.sh` copies the top note's page over the list and adjusts its links; step 4 in the script says exactly what it changes.
