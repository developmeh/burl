# The burl site

This repository holds the website for [burl](https://git.sr.ht/~ninjapanzer/burl), a desktop notebook, and the script that publishes it. It is for whoever edits or publishes the site. burl's own source is on sourcehut, at the link above.

The site's pages are not written here. They are notes in burl's project notebook. `site.burl` is a fork of those notes, `docs/` is that fork written out as HTML by burl, and GitHub Pages serves `docs/`.

## Publish

The site's notes move ahead of the site as work is done, so the site is not built from them directly. It is built from a kept version of them, and changes only when someone cuts a new one.

    ./publish.sh --status
    ./publish.sh --cut
    ./publish.sh --push

`--status` says when the kept version was cut and names each note that has changed in the notebook since. `--cut` forks the site's notes out of the notebook as they are now, checks the fork, and keeps it in place of the last one; the site does not change yet. `--push` has burl write the kept version into `docs/`, commits and pushes. `./publish.sh` alone writes `docs/` and commits nothing, so you can open `docs/index.html` in a browser first, and `--commit` commits without pushing.

The kept version is `site.burl` in this repository, committed with the pages it wrote. It is the site's release checkpoint: the repository's history has every version the site was published from, and `burl site.burl` opens the one that is live. Earlier versions come back with `git`.

`site.burl.cut` beside it is one line of text: the time of the cut. `--status` prints it and a publish puts it in its commit message.

`site.burl` is a notebook, so it shows more than the pages do: the names and public keys of the machines that sign the home notebook, and which program on which host wrote each line and when. It holds no other note, no guidance and no private key.

It needs `burl-backend` 1.80.2 or newer, `sqlite3` and `jq`. `sync-guide.sh` also needs `burl-mcp`, `perl` and `git`.

Four settings, each an environment variable:

| Variable | What it is | Default |
|---|---|---|
| `SITE_NOTEBOOK` | The notebook the site's notes are in | `~/repos/burl/burl.burl` |
| `SITE_ROOT` | The stable id of the site's top note. Its page becomes the front page | the note titled *burl* under the site plan |
| `SITE_PUBLISHED` | Where the kept version is | `site.burl`, in this repository |
| `SITE_DOMAIN` | The site's own domain, written to `docs/CNAME` | `burl.developmeh.com` |

The site is served at `https://burl.developmeh.com/`. Change `SITE_DOMAIN` only after the new domain's DNS points at GitHub Pages: a `CNAME` file naming a domain that does not answer takes the site down.

## The guide

The guide is written in the notebook, as notes under a note titled *Guide*. Edit it there, in burl, then cut and publish. Paul ruled on 2026-12-02 that the notes are the source and that `docs/guide/` in burl's repository is generated from them (the generator is not built yet).

`sync-guide.sh` is how the notes were first filled from `docs/guide/`, on 2026-12-02 at tag `v1.80.2`. It is kept for one use: `--check` names each note that differs from the repository's page, which shows whether the repository has changed a page since.

What it does:

    ./sync-guide.sh --check
    ./sync-guide.sh

The first says what a sync would do and writes nothing. The second makes a note for each guide page that has none and fills it from the newest release tag (`GUIDE_REF` names another). On the way in, a link to another guide page becomes a link to that page's note, a link to the README, a how-to or a man page becomes a link to that file on sourcehut, and a picture is attached to its note. The top of `sync-guide.sh` lists every change it makes.

It never overwrites a note that has text. A note that differs from the repository's page is named and left alone, and the script exits 3.

It writes to the notebook through `burl-mcp`, and that must be the installed release (`BURL_MCP`, default `~/.nix-profile/bin/burl-mcp`): a newer build would move the notebook to a format the installed burl cannot write.

## What a publish checks

The notebook the site comes from also holds plans and working notes that are not for publication. A cut stops, keeping nothing, if the fork holds a note that is not the site's top note or under it, or carries any guidance. A build stops if:

- the kept version carries any guidance;
- burl wrote a different number of pages than the kept version has notes.

`./publish.sh --selftest` proves the cut's first check: it passes a fork equal to the site's notes and stops on one with an extra note.

## The front page

burl's `publish-html` writes `index.html` as a list of the notes it published. A site wants its top note there. Until `publish-html` can do that itself, `publish.sh` copies the top note's page over the list and adjusts its links; step 5 in the script says exactly what it changes.
