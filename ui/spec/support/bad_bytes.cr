# Byte sequences that are not UTF-8, and lines holding each at its start,
# middle and end and before what a pattern looks for. Helpers are prefixed
# `bad_`.

BAD_SEQUENCES = [
  String.new(Bytes[0xff]),
  String.new(Bytes[0x80]),                   # a continuation byte alone
  String.new(Bytes[0xe2, 0x82]),             # a character cut short
  String.new(Bytes[0xc0, 0x80]),             # an overlong form
  String.new(Bytes[0xed, 0xa0, 0x80]),       # a surrogate
  String.new(Bytes[0xf4, 0x90, 0x80, 0x80]), # above the range
]

def bad_lines(bad : String) : Array(String)
  [
    "#{bad}start", "mid#{bad}dle", "end #{bad}", "#{bad}[x] a", "a #{bad}+tag @#{bad}",
    "#{bad}[[Link]] [[a#{bad}]]", "| a#{bad}| b |", "#{bad}# not a heading", "## Head#{bad}#",
    "- [ ] #{bad}[x]", "- [x] a#{bad}", "due:2026-01-01#{bad} rec:1w#{bad}", "![[#{bad}]] <!-- #{bad} -->",
  ]
end
