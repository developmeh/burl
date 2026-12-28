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

Each time a program opens a file, *burl-mount* adds a line to
_mount-reads.log_ in burl's state folder, normally
_~/.local/state/burl/_. The line holds the time, the note's id and version,
and the program's name and process id. It holds no title and no text. The
file is readable by you alone. Lines are dropped after 30 days, or sooner
to keep the file under 4 MiB.

# CAUTIONS

Any program you run can read the folder. Indexers, backup tools and cloud
sync programs may copy what they find there. A file manager reads the start
of each file in a folder you open.

Do not run build or test tools inside a mounted notebook that somebody else
wrote.

# EXAMPLES

```
mkdir ~/notes
burl-mount ~/Documents/work.burl ~/notes &
grep -r budget ~/notes
fusermount3 -u ~/notes
```

# SEE ALSO

*burl-mcp*(1), *burl-backend*(1)
