# A valid file: both defs extract.
def note_title(line : String) : String
  line.split(":").first
end

def note_body(line : String) : String
  line.split(":", 2).last
end
