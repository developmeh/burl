# Attachments and pictures

[Guide](README.md)

How to store files in a notebook and show pictures in a note. For anyone using the desktop app.

## Attach a file

Drag a file onto the window, or click **+ add file** in the **ATTACHMENTS** section of the [context column](notebooks-and-tree.md#the-parts-of-the-window). The file is stored inside the `.burl`, so it travels with the notebook. A file over 50 MB (a setting, from 1 to 64) is kept as a link to the file on this machine instead. Its row ends in `(link)`, and it does not travel with a copy.

Click an attachment row to open the file with your system's opener. Removing a row asks first.

A [recipe](recipes.md) step or an [assistant](ai-assistants.md) can rename an attachment or move it to another note. A rename rewrites the links that name the file, and is refused, naming the link, if one cannot be rewritten safely. Moving a picture out of a markdown note leaves an embed where it was, so it still shows in place.

A copy exported **Without attachments...** shows `absent` after the size on rows whose bytes are missing; see [export and sync](export-and-sync.md).

## Show a picture

Dropping an image writes `![name](name)` into the note, and the picture draws in the reading view, fitted to the pane and never enlarged. The picture scale (10 to 100 percent) is a setting; see [settings and command line](settings-and-command-line.md).

SVG files draw inline too, without loading anything from the web. If an SVG names pictures on your disk, burl offers to copy them in.

Video and audio attach but are not played; the note shows the alt text.

## Questions this page answers

- How do I add a file to a note?
- Where is the attached file stored?
- What happens to a very large file?
- How do I show an image in a note?
- Can I play video or audio in a note?
- What does `(link)` or `absent` mean on an attachment row?
