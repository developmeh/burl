# Export, copies and sync

[Guide](README.md)

How to get notes out of burl, hand a copy of a notebook to another machine, and bring changes back. For people using the desktop app; the command-line equivalents are noted where they exist.

## Export

Menu F10 offers four exports (SQL, Markdown and HTML, plus a copy without attachments), each into a file or folder you choose. The window stays usable while it runs and the footer shows "exporting...".

- **Export SQL...** writes the whole notebook as an SQL script.
- **Export Markdown...** writes a folder of `.md` files mirroring the tree.
- **Export HTML...** writes a static site (`index.html` plus a page per note). The chooser asks for relative or absolute links. Command line: `burl-backend export-html`.
- **Without attachments...** writes a smaller `.burl` that keeps each attachment's name and size but not its contents. The original is untouched.

Attachments missing from such a copy show as "absent" in the ATTACHMENTS section. `burl-backend rehydrate` fetches them back from a host that has them; there is no menu entry for that.

## Hand a copy to another machine

To open your notebook on a second computer, choose menu F10 > **Serve**, which opens the "Serve or pull" panel. **Start** shares a frozen copy of the open notebook. The panel shows an address, a fingerprint and a six-digit code that changes every 30 seconds. The other computer needs the address and the current code.

- By default only this machine can connect. Tick the LAN box to allow others on the network.
- Tick "Let a device with the code send changes back" to allow upload; otherwise the host is read-only.
- A browser that opens the address gets a sign-in page asking for the code. After signing in it can download the notebook, hand it to its own burl with **Import into my burl** (burl asks before merging anything), or upload a copy back. Upload is refused unless sending changes back is ticked.

The transfer is not encrypted, and anyone who sees the code can fetch the notebook. Addresses are typed by hand; burl does not discover hosts. The command line equivalent is `burl-backend serve`.

## Pull from a host

In the same panel, type the host's address and code and click **Pull**, then **Fetch**. The copy is downloaded and the import preview opens.

## Bring changes back

Menu F10 > **Import from a copy...** and choose a copy of this notebook (one made with **Save as...**, one pulled from a host, or a plain file copy). A preview shows what would change. Nothing merges until you click **Apply**. Changes that cannot be combined are queued; menu F10 > **Resolve conflicts (N)** lets you pick **Keep mine**, **Take theirs**, or edit the text. There is no "keep both" option. Without the window, `burl-backend merge` applies the copy and `burl-backend resolve` takes `mine` or `theirs` for each queued conflict.

Step by step: [Reintegrate a copy](../how-to/reintegrate-a-copy.md).

A copy is matched to your notebook by stable ids, and the merge needs a shared earlier state; see [stable ids and history](notebooks-and-tree.md#stable-ids-and-history).

## Questions this page answers

- How do I export my notes to markdown, HTML or SQL?
- How do I make a smaller copy without attachments?
- How do I share a notebook with my other computer?
- What is the six-digit code in the Serve panel?
- How do I merge changes from a copy back in?
- What does "N conflicts" in the footer mean?
