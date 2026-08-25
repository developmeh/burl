# Third-party licences

Work by other people that burl carries **in its own source**, with the
licence text and where it was read.

This is not the list of things burl links against — raylib, raygui,
SQLite, cmark-gfm, DejaVu and the Crystal shards arrive as nix store
paths and carry their own licences with them. This file is for material
that has been *transcribed into this repository*, where nothing else
would say where it came from.

Every entry names the file the licence was read from and the date it was
read. Re-read them rather than trusting this file if you are about to
redistribute burl: an upstream repository can relicense, and a claim
copied forward is not a licence check.

---

## base16 colour schemes (`ui/src/burl_ui/theme.cr`)

Burl's themes are base16 schemes (ticket #164). Two of the three it
ships are other people's; the third (`burl`) is burl's own ten colours
and carries no third-party claim.

Two pieces of work are involved in each, and they are not the same
piece. The **palette** is the original author's choice of colours. The
**base16 rendition** — which of those colours lands in which of the
sixteen base16 slots — is a separate editorial decision made by whoever
wrote the scheme's `.yaml`, and it is the thing actually transcribed
into `theme.cr`. Both are credited.

### Solarized Light

- Palette: **Ethan Schoonover**, <https://github.com/altercation/solarized>
- base16 rendition: `base16/solarized-light.yaml` in
  <https://github.com/tinted-theming/schemes>, `author:` field
  "Ethan Schoonover (modified by aramisgithub)"

Verified 2026-08-23 by reading `LICENSE` at the root of
`altercation/solarized` (confirmed by the GitHub licence API as SPDX
`MIT`):

> Copyright (c) 2011 Ethan Schoonover
>
> Permission is hereby granted, free of charge, to any person obtaining a copy
> of this software and associated documentation files (the "Software"), to deal
> in the Software without restriction, including without limitation the rights
> to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
> copies of the Software, and to permit persons to whom the Software is
> furnished to do so, subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in
> all copies or substantial portions of the Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
> IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
> FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
> AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
> LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
> OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
> THE SOFTWARE.

### One Light

- Palette: **GitHub Inc.**, Atom's One Light syntax theme,
  <https://github.com/atom/one-light-syntax>
- base16 rendition: `base16/one-light.yaml` in
  <https://github.com/tinted-theming/schemes>, `author:` field
  "Daniel Pfeifer (http://github.com/purpleKarrot)"

Verified 2026-08-23 by reading `LICENSE.md` at the root of
`atom/one-light-syntax` (confirmed by the GitHub licence API as SPDX
`MIT`). It is the MIT text above, opening:

> Copyright (c) 2016 GitHub Inc.

### tinted-theming/schemes

Both renditions above come from this repository, so its licence covers
the transcription in `theme.cr` as much as the upstream palettes do.

Verified 2026-08-23 by reading `LICENSE` on the `spec-0.11` branch of
<https://github.com/tinted-theming/schemes> (confirmed by the GitHub
licence API as SPDX `MIT`). It is the MIT text above, opening:

> Copyright (c) 2022 Tinted Theming (https://github.com/tinted-theming)

The base16 slot definitions quoted in `theme.cr` and argued with in
`palette.cr` are from `styling.md` in
<https://github.com/chriskempson/base16>, the specification every scheme
in that repository is written against.

### Gruvbox Light — considered and not shipped

Recorded because "we did not get round to it" and "we checked and
decided against it" look identical a year later.

`morhetz/gruvbox` carries **no `LICENSE` file**. Checked 2026-08-23:
the repository root holds `.github`, `CHANGELOG.md`, `README.md`,
`autoload`, `colors`, `gruvbox_256palette.sh`,
`gruvbox_256palette_osx.sh` and `package.json`, and the GitHub licence
API returns 404 for it. Its only licence statement is a
`"license": "MIT"` field in `package.json`, beside
`"author": "Pavel Pertsev <morhetz@gmail.com>"`.

That is establishable, and it is thinner than a licence text. Combined
with a second, independent reason not to ship it — base16-gruvbox-light
puts `#bdae93` in `base03` against a `#fbf1c7` page, 1.9:1, and
`palette.cr` maps code comments there — One Light was taken instead. If
somebody wants Gruvbox later, the licence question is the one to settle
first, upstream.
