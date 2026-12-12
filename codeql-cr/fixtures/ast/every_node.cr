# Every Crystal::ASTNode class and every field the parser can fill, at
# least once. It parses; it is not meant to compile.
require "./other"

# A documented annotation.
annotation Tagged
end

# A documented alias.
alias Number = Int32 | Float64

# A documented constant.
LIMIT = 0x10_u8

# A comment above an annotation documents the annotation.
@[Flags]
enum Color : UInt8
  Red
  Green = 2
end

# A documented enum.
enum Size
  # A documented member.
  Small
end

@[Link("m")]
lib Linked
end

# A documented lib.
lib LibM
  # A documented type.
  type Handle = Void*
  # A documented struct.
  struct Pair
    # A documented field.
    left : Int32
    right : Int32
  end
  union Either
    a : Int32
  end
  # A documented variable.
  $errno = real_errno : Int32
  $plain : Int32
  # A documented fun.
  fun cos = "cos"(x : Float64, ...) : Float64
  fun plain_fun
end

# A documented module.
module Shape(*T)
  # A documented macro.
  macro define(name, *rest, **options, &block)
    def {{ name.id }}
      {% if options[:flag] %}
        %tmp = 1
        %other{name, 2} = 2
      {% else %}
        nil
      {% end %}
      {% unless rest.empty? %} 1 {% end %}
      {% for key, index in rest %}
        {{ key }}
      {% end %}
      {% verbatim do %}
        {{ untouched }}
      {% end %}
      \{{ escaped }}
    end
  end

  macro bare
  end

  extend self
end

# A documented class.
abstract class Base(*T) < Reference
  include Shape(Int32)

  # A documented declaration.
  @count : Int32 = 0
  @@total = 0
  @[Tagged(1, kind: :a)]
  property name : String?
  # A documented call.
  getter size : Int32
  record Frame,
    # A documented argument.
    depth : Int32

  # A documented abstract def.
  abstract def area : Float64

  # A documented def.
  def initialize(@count, @[Tagged] other label : String = "x", *rest : Int32, key : Symbol = :k, **opts, &block : Int32, String -> Bool)
    super
    @name = label
    previous_def
    yield 1, "a"
  end

  protected def self.build(x : T, y = __LINE__, file = __FILE__, dir = __DIR__, last = __END_LINE__) : self forall T
    new(x)
  end

  private def helper(*, named : Int32) : Nil
    with self yield(named)
  end

  def ==(other : self)
    true
  end
end

struct Point
  def x=(value)
    @x = value
  end

  def to_unsafe : Pointer(Void)
    pointerof(@x).as(Void*)
  end
end

def top(a, b = nil)
  # Literals.
  n = nil
  t = true && false || !a
  i = 1 + 2.5_f32 - 0b11 * 0o7 / 1e3
  c = 'c'
  s = "plain"
  interp = "a#{a}b#{b.to_s}c"
  heredoc = <<-TEXT
    line #{i}
    TEXT
  sym = :symbol
  quoted_sym = :"quoted symbol"
  arr = [1, 2, 3]
  empty = [] of Int32
  words = %w(a b)
  symbols = %i(a b)
  typed = Set{1, 2}
  hash = {"k" => 1, :j => 2}
  empty_hash = {} of String => Int32
  typed_hash = Hash{"a" => 1}
  tuple = {1, "two"}
  named = {a: 1, "b c": 2}
  range = 1..2
  exclusive = 1...2
  regex = /a#{s}b/imx
  plain_regex = /abc/
  command = `ls #{s}`
  proc = ->(x : Int32) { x + 1 }
  pointer = ->top(Int32, String)
  method_pointer = ->s.size
  global_pointer = ->::top

  # Variables and assignments.
  x, y = 1, 2
  first, *others = arr
  n ||= 3
  i += 1
  arr[0] = 4
  $~
  $1
  $?
  _ = 5
  z = uninitialized Int32
  w : Int32 = 6
  u : Int32

  # Calls.
  top(1, b: 2)
  top 1, 2 do |m, (p, q), *r|
    m
  end
  arr.each { |e| puts e }
  arr.map &.to_s
  arr.map(&proc)
  arr.each_with_index { |(e, f), g| e }
  s.@value
  ::Top.new
  Base(Int32).build(1)
  a.b?.c!
  a.is_a?(String)
  a.nil?
  a.responds_to?(:size)
  a.as(String)
  a.as?(String)
  a.try &.size
  a[1]?
  a.x = 2
  -i
  f = ->{ }
  out_call(out result)
  splat_call(*arr, **named)
  Foo.class
  typeof(a, b)
  sizeof(Int32)
  instance_sizeof(Base)
  alignof(Int32)
  instance_alignof(Base)
  offsetof(Point, @x)
  __LINE__

  # Types.
  v1 : Int32 | String = 1
  v2 : Array(Int32)? = nil
  v3 : Int32* = nil
  v4 : Int32[3] = nil
  v5 : Proc(Int32, String) = nil
  v6 : Int32, String -> Bool = nil
  v7 : -> = nil
  v8 : ::Foo::Bar = nil
  v9 : NamedTuple(a: Int32) = nil
  v10 : Foo.class = nil
  v11 : typeof(a) = nil
  v12 : _ = nil
  v13 : self = nil
  v14 : (Int32 | String) = nil
  v15 : Foo(*T) = nil

  # Control.
  if a
    1
  elsif b
    2
  else
    3
  end
  unless a
    1
  else
    2
  end
  a ? 1 : 2
  return 1 if a
  while a
    break 1 if b
    next 2
  end
  until a
    break
    next
  end
  case a
  when 1, 2
    1
  when .odd?
    2
  when String then 3
  else
    4
  end
  case {a, b}
  when {Int32, _}
    1
  end
  case a
  in Int32
    1
  in String
    2
  end
  case
  when a
    1
  end
  select
  when m = ch.receive
    m
  when timeout(1.second)
    1
  else
    2
  end
  begin
    1
  rescue e : IO::Error | ArgumentError
    2
  rescue RuntimeError
    3
  rescue ex
    4
  else
    6
  ensure
    7
  end
  x = 1 rescue 2
  y = 1 ensure 2
  (1; 2)
  begin
    1
    2
  end
  asm("nop")
  asm("mov $$1, %eax" : "={eax}"(x), "r"(y) : "r"(a), "m"(b) : "eax", "cc" : "volatile", "alignstack", "intel", "unwind")
  return
end

private def hidden
end

# A documented private constant.
private CONSTANT = 1

protected class Hidden
end

private module HiddenModule
end

private enum HiddenEnum
  A
end

private alias HiddenAlias = Int32

private lib HiddenLib
end

private macro hidden_macro
end

private hidden_call

class Outer::Inner < Base(Int32)
  private getter value
end

struct Generic(T, U)
end

{% if flag?(:x) %}
  top_level_macro_text
{% elsif flag?(:y) %}
  other_text
{% end %}

{% for name in %w(a b) %}
  def gen_{{ name.id }}; end
{% end %}

{% begin %}
  {{ 1 + 2 }}
{% end %}

{{ run("./helper", 1).id }}

fun exported(argc : Int32) : Int32
  0
end
