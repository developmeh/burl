# Text outside ASCII, to pin how columns are counted: the parser counts
# characters, and the two strings below have characters of two, three and
# four bytes before the calls that follow them on the same line.
"é"; two_bytes
"日本"; three_bytes
"😀"; four_bytes
naïve = "ünïcödé #{two_bytes} ✓"
