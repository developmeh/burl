burl-mount(1)

# NAME

burl-mount - show the notes of a .burl notebook as files in a folder

# SYNOPSIS

*burl-mount* _NOTEBOOK_ _FOLDER_++
*burl-mount* (*--help*|*--version*)

# DESCRIPTION

*burl-mount* shows the notes of _NOTEBOOK_ as files in _FOLDER_, so a
program that opens files can read them. It runs until you unmount the
folder or press Ctrl-C. It needs Linux and FUSE 3 (*fusermount3*(1)).

_FOLDER_ must be an empty folder of yours. Only you can read what appears
in it.

The files are read-only: saving is refused with the system's read-only
error. The notebook itself is never changed, and *burl-mount* reads only a
notebook of the format it was built for.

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
