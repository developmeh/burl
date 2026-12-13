# The control for the macro work: one small program with each kind of
# expansion. expanded/run.sh type-checks it and must print the two
# *.expansions.jsonl files here, which the tests in this directory load.
require "./macros"

# Macros of the standard library: each writes methods that are nowhere in
# this file.
class Note
  getter title : String
  property? pinned = false

  def initialize(@title : String)
  end
end

record Point, x : Int32, y : Int32

# A macro of this program's, one that calls another, and one given a block.
class Labels
  named plain
  named_twice left, right

  def count : Int32
    total = 0
    twice do
      total += 1
    end
    total
  end
end

# Code for one system only. The compiler expands the branch for the
# system it is asked about, and the other branch is never parsed.
{% if flag?(:darwin) %}
  def open_command : String
    "open"
  end
{% else %}
  def open_command : String
    "xdg-open"
  end
{% end %}

# A loop that writes three methods, and a value pasted inside a method.
class Sizes
  {% for name, index in %w(small medium large) %}
    def {{ name.id }} : Int32
      {{ index }}
    end
  {% end %}

  def kind : String
    {{ @type.name.stringify }}
  end
end

# Hooks: the compiler expands them where a class inherits or includes, and
# `finished` once at the end.
class Base
  macro inherited
    def self.base_name : String
      "Base"
    end
  end
end

class Derived < Base
end

module Tagged
  macro included
    def tag : String
      {{ @type.name.stringify }}
    end
  end
end

class Tag
  include Tagged
end

macro finished
  def finished_ran : Bool
    true
  end
end

# A call to a method that does not exist expands `method_missing`.
class Anything
  macro method_missing(call)
    {{ call.name.stringify }}
  end
end

# The compiler expands a macro only in code it types. `called` is typed,
# and `never_called` is not, so the macro call inside it is not expanded.
class Reach
  def called : String
    String.build { |io| io << {{ "typed" }} }
  end

  def never_called : String
    String.build { |io| io << {{ "untyped" }} }
  end
end

# A method typed for two kinds of argument expands its macro twice, with
# the same text.
def describe(value) : String
  {{ "described" }} + value.to_s
end

note = Note.new("a")
note.title
note.pinned?
Point.new(1, 2).x
labels = Labels.new
labels.plain
labels.left
labels.count
open_command
Sizes.new.small
Sizes.new.kind
Derived.base_name
Tag.new.tag
finished_ran
Anything.new.whatever
Reach.new.called
describe(1)
describe("one")
