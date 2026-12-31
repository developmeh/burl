burl-mount(1)

# NAME

burl-mount - show the notes of a .burl notebook as files in a folder

# SYNOPSIS

*burl-mount* [*--write*] [*--note* _id_] _NOTEBOOK_ _FOLDER_++
*burl-mount* (*--help*|*--version*)

# DESCRIPTION

*burl-mount* shows the notes of _NOTEBOOK_ as files in _FOLDER_, so a
program that opens files can read them. It runs until you unmount the
folder or press Ctrl-C. It needs Linux and FUSE 3 (*fusermount3*(1)).

_FOLDER_ must be an empty folder of yours. Only you can read what appears
in it.

Without *--write* the files are read-only: saving is refused with the
system's read-only error, and the notebook is never changed. With it, see
*SAVING*. Either way *burl-mount* reads only a notebook of the format it was
built for.

A change made in burl shows the next time you open the file. A file that
is already open keeps the text it had when it was opened. An editor that
watches for changes is not told of them; use its reload command.

# SWITCHING IT ON

With Nix, _programs.burl-mount.enable = true;_ installs *burl-mount*, from the
flake's _nixosModules.burl-mount_ or _homeManagerModules.burl-mount_. The
NixOS one also sets up FUSE. The home-manager one cannot: on NixOS set
_programs.fuse.enable = true;_ in the system configuration, and on another
system install its fuse3 package. It is off unless enabled, and nothing is
mounted until you run *burl-mount*.

# FILES AND NAMES

Each note is one file, _TITLE_*.note.*_ENDING_. A note's children are in a
folder named _TITLE_ beside it.

|[ *Note*
:[ *Ending*
|  Markdown
:  md
|  Recipe
:  recipe
|  Code
:  its language, such as py or json; otherwise txt
|  Any other
:  txt

A slash in a title appears as a division slash (U+2215). A leading dot,
dash or space appears as an underscore. Where two names would be the same,
the newer note's name ends in *~* and part of its id.

Notes in Deleted are not shown. Guidance, remarks and attachments are not
shown.

# SAVING

*burl-mount --write* lets a file that is saved change its note. *Every note in
the notebook can then be replaced by any program you run*, a script or an
assistant with file tools included, without going through *burl-mcp*(1).

*>* and *cp* replace a note's whole text. One wrong command rewrites a note.
A save that would leave a note empty, or holding only blank space, changes
nothing, and *burl-mount* prints a line saying so.

A save is taken when a program syncs the file, when the program that opened it
closes it after writing, and otherwise at the last close. A program that saves
in steps can leave each step in the note.
*fsync* is a save: a program that syncs between two writes saves the text as
it stands halfway.

A program that dies while it writes can leave the part it had written as the
note's text: *burl-mount* cannot tell a program that finished from one that was
stopped, and saves what the file holds when it is closed. History keeps the
text from before.

burl merges a save with what changed since the program read the file. A file
does not say which version it came from, so this is a guess from what that
program was given; where it cannot tell, lines wait on a card for you to
decide and the note keeps its own. Two changes to different words of one line
are joined; two changes to the same word wait on a card. A tick put on a
question's option in a file is not an answer: the note keeps its line and yours
waits on the card. An option added to an answered question stays unticked, and
*burl-mount* prints a line when that happens. It also prints one when a save it
keeps for a newer burl, below, has ticks left out.

*--write* opens only a notebook in this build's format and never upgrades one:
run *burl-backend upgrade* first. One *--write* mount of a notebook runs at a
time. If a newer burl upgrades the notebook while it is mounted, a program that
already had a file open is told its save worked, and the save is kept in the
notebook's write log for the newer burl to take. Files can no longer be opened,
so an editor that opens the file again to save, as vim does, reports an error
and still has the text; unmount, and mount again with the newer *burl-mount*.
When the newer burl takes such a save, a note that was deleted for good
meanwhile comes back as a new note, one for each save kept for it. For a
program that had not read the note, a line deleted meanwhile is added back.

# ONE NOTE AND WHAT IS UNDER IT

*--note* _id_ shows the note of that id at the top of the folder, with what is
under it, and nothing else. _id_ is the note's 32 hex digits or its
_burl://note/_ link. With *--write*, only those notes can be saved; a note
moved out while mounted refuses the save, and _\_not-saved/_ shows only texts
of notes inside. It limits what is in the folder, not what a program can read:
the notebook file is still yours to open.

# EDITORS AND THEIR OWN FILES

vim, nano, VS Code, pluma and *sed -i* can save a note through *--write*.

Some of them make a file of their own beside the note: a swap file, a backup,
or a new copy that is renamed over the note, which saves it. Those are taken
under the names these programs use and no others. They are held in memory: a
listing does not show them, and they are gone at unmount, so an editor cannot
recover from a swap file after that. A file holds
4 MiB at most, and there is room for 32 files and 16 MiB in all; past that the
program is told there is no space.

Such a file holds note text. The program that made it opens it without a line
in the log; any other program's open is logged, under the note it stands
beside, or the folder for a new copy, with *temp* for the version. A new copy
not yet renamed when *burl-mount* ends is gone, and a line says so.

No other file or folder can be made, and nothing can be renamed or removed, so
*sed -i.bak* fails.

Windows line ends in a saved file are taken as plain ones, unless the note
already has them.

# SAVES THAT ARE REFUSED

A save is refused, and the program gets an error, when the file is not text
(not UTF-8, or it holds a NUL byte), is over 4 MiB or 100,000 lines, its note
is gone, or the notebook is busy for 5 seconds or cannot be
written. Some programs do not report the error: a redirect in a shell can fail
without a word.

A save waits while an import holds the notebook, and is refused if that lasts
5 seconds.

An archived note cannot be opened for writing: the program gets the system's
read-only error.

*burl-mount* keeps the refused text and prints where: in
_~/.local/state/burl/mount-unsaved/_, one folder for each notebook, one file
for each text, named by the note's id and the time. This is note text outside
the notebook, and it stays when its note is deleted. Only you can read it. A
file older than 30 days is removed when a *--write* mount next starts or keeps
a text, and the oldest go sooner to stay under 16 MiB; delete them yourself at
any time.

# TEXT THAT WAS NOT SAVED

While *burl-mount* holds a refused text, the mounted folder has _\_not-saved/_
at the top: one read-only file for each, named by the note's title and the
time. An open there is logged under the note with *not-saved* for the version.
A text of a note that is deleted is not shown; its file is still there.
A text that could not be written to the folder above is held in memory, and
is lost at unmount.

# WHAT IS RECORDED

Each time a program opens a file, *burl-mount* adds a line to a log in burl's
state folder, normally _~/.local/state/burl/_. The line holds the time, the
note's id and version, and the program's name and process id. It holds no
title and no text.

There are two logs, and a program's opens can be split between them, so look
in both:

- _mount-reads.log_ takes a program's first 16 opens in a minute.
- _mount-search-reads.log_ takes the rest, so that a search pushes out only
  older searches. When all programs together have opened 200 files in a
  minute, later opens go here too.

Each log keeps one older file beside it, with _.1_ at the end. The first line
of each file says from what time it is complete (_complete_from_), and
whether lines came before that (_earlier_rows_). Lines are dropped after 30
days, or sooner to keep _mount-reads.log_ and its older file under 4 MiB, and
the search log and its older file under 32 MiB. When a line cannot be written,
the file is not opened.

The logs are readable by you alone. They are a record of what honest programs
opened: any program that runs as you can edit or delete them.

# CAUTIONS

Any program you run can read the folder. Indexers, backup tools and cloud
sync programs may copy what they find there. A file manager reads the start
of each file in a folder you open.

Do not run build or test tools inside a mounted notebook that somebody else
wrote.

Listing a folder is not logged, so a program can read every title without a
line in a log. Neither is a program that was handed a file already open.

Do not mount inside a folder whose files a program obeys by their place, such
as _.claude_.

# EXAMPLES

```
mkdir ~/notes
burl-mount ~/Documents/work.burl ~/notes &
grep -r budget ~/notes
fusermount3 -u ~/notes
```

# SEE ALSO

*burl-mcp*(1), *burl-backend*(1)
