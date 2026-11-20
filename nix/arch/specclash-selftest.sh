#!/usr/bin/env bash
# `checks.burl-spec-clash-selftest`: `specclash-check.sh` run over fixture
# trees whose answers are known.
#
# Usage: SPECCLASH=<producer binary> bash specclash-selftest.sh
#
# Each red fixture is two spec files whose defs differ in one property
# that Crystal ignores, so it fails for that reason and no other, and the
# assertion names the key it must report. Each silent fixture differs in
# one property Crystal keeps, or puts a def where it is only text. The
# signature rules are measured in `specclash.cr`'s header; this file is
# what fails if the producer stops following them.
#
# The refusals are asserted as well, because each is a way the check
# could report clean having looked at nothing: no suites, no defs, a
# producer that died, a require it could not follow, a spec file it did
# not read, and a rule with no baseline.
set -uo pipefail

: "${SPECCLASH:?SPECCLASH must name the producer binary built from specclash.cr}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
check="$here/specclash-check.sh"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

failures=0
checked=0
rule_file="no-method-is-defined-in-two-spec-files-of-one-suite.txt"

# A store holding this rule's baseline, empty: every clash is new.
mkdir -p "$work/store"
: >"$work/store/$rule_file"

# `fx <tree> <path> <text>`: write one fixture file.
fx() {
  mkdir -p "$(dirname "$work/$1/$2")"
  printf '%s\n' "$3" >"$work/$1/$2"
}

# `expect <exit> <name> <tree> [<text the output must hold>...]`
expect() {
  local want="$1" name="$2" tree="$3"
  shift 3
  local got
  ARCH_STORE="${STORE:-$work/store}" SPECCLASH="${PRODUCER:-$SPECCLASH}" \
    bash "$check" "$work/$tree" >"$work/out" 2>&1
  got=$?
  checked=$((checked + 1))
  if [ "$got" != "$want" ]; then
    echo "specclash-selftest: FAIL -- $name: expected exit $want, got $got" >&2
    sed 's/^/    /' "$work/out" >&2
    failures=$((failures + 1))
    return
  fi
  local text
  for text in "$@"; do
    if ! grep -qF -- "$text" "$work/out"; then
      echo "specclash-selftest: FAIL -- $name: output does not name '$text'" >&2
      sed 's/^/    /' "$work/out" >&2
      failures=$((failures + 1))
      return
    fi
  done
}

# `pair <tree> <a body> <b body>`: two spec files in suite `s`.
pair() {
  fx "$1" s/spec/a_spec.cr "$2"
  fx "$1" s/spec/b_spec.cr "$3"
}

red() {
  local name="$1" tree="$2" key="$3"
  expect 1 "$name" "$tree" "s/spec/a_spec.cr" "s/spec/b_spec.cr" "$key"
}

# --- refused: the property differs and Crystal ignores it -----------------

# lane-openbad's shape: one returns Bool, the other Nil.
pair ret 'class App
  def h(id : Int64) : Bool
    true
  end
end' 'class App
  def h(id : Int64) : Nil
  end
end'
red "a return type does not separate two defs" ret "s:App#h(Int64)"

pair names 'class App
  def h(x : Int64)
  end
end' 'class App
  def h(y : Int64)
  end
end'
red "a positional parameter name does not separate two defs" names "s:App#h(Int64)"

# The scope spelled two ways, with blocks opening `end`s before the class
# so that a reader counting `end`s would lose its place.
pair scope 'describe "x" do
  it "y" do
    if true
      [1].each { |i| i }
    end
  end
end

module M
  class App
    def h
    end
  end
end' 'class M::App
  def h
  end
end'
red "a nested scope and a path scope are one scope" scope "s:M::App#h()"

pair classpriv 'class App
  private def h
  end
end' 'class App
  def h
  end
end'
red "private inside a class does not separate two defs" classpriv "s:App#h()"

pair toplevel 'def h(x)
end' 'def h(y)
end'
red "a public top-level def in two files clashes" toplevel "s:(top-level)#h(_)"

pair defaults 'class App
  def h(x = 1)
  end
end' 'class App
  def h(x = 2)
  end
end'
red "a default value does not separate two defs" defaults "s:App#h(_=)"

pair blocks 'class App
  def h
    yield
  end
end' 'class App
  def h(&)
  end
end'
red "a yield and an & parameter are one block signature" blocks "s:App#h(&_)"

# One type spelled two ways is one restriction (burl-support's break
# pass; each pair measured to replace on 1.19.1).
pair nilable 'class App
  def h(x : Int32?)
  end
end' 'class App
  def h(x : Int32 | Nil)
  end
end'
red "T? and T | Nil are one type" nilable "s:App#h(Int32|Nil)"

pair rooted 'class App
  def h(x : Int64)
  end
end' 'class App
  def h(x : ::Int64)
  end
end'
red "a leading :: does not change a type" rooted "s:App#h(Int64)"

pair qualified 'module Burl
  class App
    def h(x : Note)
    end
  end
end' 'class Burl::App
  def h(x : Burl::Note)
  end
end'
red "a qualified and an unqualified name are one type" qualified "s:Burl::App#h(Note)"

pair unionorder 'class App
  def h(x : Int32 | String)
  end
end' 'class App
  def h(x : String | Int32)
  end
end'
red "a union in another order is one type" unionorder "s:App#h(Int32|String)"

# `Bool?` inside a union parses as a union inside a union, and only a
# flattened sort puts Int32 between Bool and Nil.
pair nested 'class App
  def h(x : Bool? | Int32)
  end
end' 'class App
  def h(x : Int32 | Bool | Nil)
  end
end'
red "a union nested in a union is one flat union" nested "s:App#h(Bool|Int32|Nil)"

pair generic 'class App
  def h(x : Array(Int32?))
  end
end' 'class App
  def h(x : Array(Nil | ::Int32))
  end
end'
red "a type spelled two ways inside a generic is one type" generic "s:App#h(Array(Int32|Nil))"

# Three more spellings measured to replace on 1.21.0 (plan 281's backlog,
# from burl-support's read of 778e89d6): each of these went uncaught when
# a metaclass or a named argument was keyed by its text.
pair metaclass 'class App
  def h(x : Foo.class)
  end
end' 'class App
  def h(x : ::Foo.class)
  end
end'
red "a metaclass is keyed by its type's key" metaclass "s:App#h(Foo.class)"

pair namedarg 'class App
  def h(x : NamedTuple(a: Int32))
  end
end' 'class App
  def h(x : NamedTuple(a: ::Int32))
  end
end'
red "a named argument is keyed by its value's key" namedarg "s:App#h(NamedTuple(a:Int32))"

pair namedorder 'class App
  def h(x : NamedTuple(a: Int32, b: String))
  end
end' 'class App
  def h(x : NamedTuple(b: String, a: Int32))
  end
end'
red "named arguments in another order are one type" namedorder "s:App#h(NamedTuple(a:Int32,b:String))"

# The parser writes a tuple literal as `::Tuple(...)`, and Crystal treats
# it as that spelling: it replaces `::Tuple(...)` (red here) and is kept
# apart from `Tuple(...)` (silent, below).
pair tuplelit 'class App
  def h(x : {Int32, String})
  end
end' 'class App
  def h(x : ::Tuple(Int32, String))
  end
end'
red "a tuple literal and ::Tuple(...) are one type" tuplelit "s:App#h(::Tuple(Int32,String))"

# The one place it refuses real overloads: a type is keyed by its last
# name, so two different `Note`s read as one (specclash.cr's header).
pair lastname 'class App
  def h(x : A::Note)
  end
end' 'class App
  def h(x : B::Note)
  end
end'
red "two types sharing a last name are refused, as documented" lastname "s:App#h(Note)"

pair selfdef 'class App
  def self.h
  end
end' 'class App
  def self.h
  end
end'
red "a class method in two files clashes" selfdef "s:App#self.h()"

pair mixed 'class App
  def h
    previous_def
  end
end' 'class App
  def h
    1
  end
end'
red "a plain def beside a wrapper is refused" mixed "s:App#h()"

# `previous_def` as text is not a call to it.
pair fakewrap 'class App
  def h
    "previous_def"
  end
end' 'class App
  def h
    "previous_def"
  end
end'
red "previous_def in a string is not a wrapper" fakewrap "s:App#h()"

# The helper is not a spec; it is reached through a require.
fx helper s/spec/a_spec.cr 'require "./support/helper"'
fx helper s/spec/support/helper.cr 'class App
  def h
  end
end'
fx helper s/spec/b_spec.cr 'class App
  def h
  end
end'
expect 1 "a helper a spec requires is part of the suite" helper \
  "s/spec/support/helper.cr" "s/spec/b_spec.cr" "s:App#h()"

# --- silent: the property differs and Crystal keeps it --------------------

pair arity 'class App
  def us_frame!
  end
end' 'class App
  def us_frame!(dt : Float64)
  end
end'
expect 0 "an overload by arity is two methods" arity

pair types 'class App
  def h(x : Int64)
  end
end' 'class App
  def h(x : String)
  end
end'
expect 0 "an overload by type is two methods" types

pair genargs 'class App
  def h(x : Array(Int32))
  end
end' 'class App
  def h(x : Array(String))
  end
end'
expect 0 "a generic with other arguments is another type" genargs

# A generic's own name is kept as written: Crystal keeps both defs of
# each pair (measured on 1.21.0), and the key used to read the name by
# its last part and refuse them.
pair tuplebare 'class App
  def h(x : {Int32, String})
  end
end' 'class App
  def h(x : Tuple(Int32, String))
  end
end'
expect 0 "a tuple literal and Tuple(...) are two methods" tuplebare

pair genpath 'module M
  class App
    def h(x : Box(Int32))
    end
  end
end' 'class M::App
  def h(x : M::Box(Int32))
  end
end'
expect 0 "a generic named with and without its path is two methods" genpath

pair privtop 'private def h
end' 'private def h
end'
expect 0 "a top-level private def is file-local" privtop

pair wraps 'class App
  def h
    previous_def
  end
end' 'class App
  def h
    previous_def + 1
  end
end'
expect 0 "a chain of wrappers all run" wraps

pair named 'class App
  def h(*, a : Int32)
  end
end' 'class App
  def h(*, b : Int32)
  end
end'
expect 0 "named-only parameters with different names are two methods" named

pair selfinst 'class App
  def self.h
  end
end' 'class App
  def h
  end
end'
expect 0 "a class method and an instance method are two methods" selfinst

pair blockless 'class App
  def h
  end
end' 'class App
  def h(&)
  end
end'
expect 0 "a block-taking def and a blockless one are two methods" blockless

pair nesting 'module M
  class App
    def h
    end
  end
end' 'class App
  def h
  end
end'
expect 0 "App inside M and App at the top are two types" nesting

pair abstract 'abstract class App
  abstract def h
end' 'class App
  def h
  end
end'
expect 0 "an abstract def is not a definition" abstract

pair onefile 'class App
  def h
  end

  def h
  end
end' 'class App
  def j
  end
end'
expect 0 "two defs in one file are not this rule's" onefile

# The guard's own marker as data: a def in a heredoc, a string and a
# comment is text, beside a real one.
pair asdata 'X = <<-CR
  class App
    def h
    end
  end
  CR
Y = "class App; def h; end; end"
# class App
#   def h
#   end
# end
class Other
  def k
  end
end' 'class App
  def h
  end
end'
expect 0 "a def in a heredoc, a string or a comment is text" asdata

fx suites s1/spec/a_spec.cr 'class App
  def h
  end
end'
fx suites s2/spec/b_spec.cr 'class App
  def h
  end
end'
expect 0 "two suites are two binaries" suites

# A file under spec/ that no spec requires is another binary's
# (ui/spec/render/rules.cr is the real one).
fx unreq s/spec/a_spec.cr 'class App
  def h
  end
end'
fx unreq s/spec/render/rules.cr 'class App
  def h
  end
end'
expect 0 "a file no spec requires is not in the suite" unreq

# --- refusals -------------------------------------------------------------

mkdir -p "$work/empty/s/src"
expect 2 "no spec files at all refuses" empty "population 'suites"

pair nodefs 'describe "x" do
end' 'describe "y" do
end'
expect 2 "spec files with no defs refuse" nodefs "population 'defs"

pair unparsed 'class App
  def h(' 'class App
  def h
  end
end'
expect 2 "a spec the parser rejects refuses" unparsed "cannot parse s/spec/a_spec.cr"

fx dangling s/spec/a_spec.cr 'require "./nothing_here"
def h
end'
expect 2 "a require into spec/ that names nothing refuses" dangling "names no file"

# A producer that skips a spec file: the real one minus every row for b.
# The shebang is this bash: a build sandbox has no /usr/bin/env.
cat >"$work/skipper" <<EOF
#!$BASH
"$SPECCLASH" "\$@" | grep -v 'b_spec.cr'
EOF
chmod +x "$work/skipper"
pair skipped 'class App
  def h
  end
end' 'class App
  def h
  end
end'
PRODUCER="$work/skipper" expect 2 "a spec file the producer did not read refuses" skipped \
  "s/spec/b_spec.cr"

mkdir -p "$work/nostore"
STORE="$work/nostore" expect 1 "a rule with no baseline refuses" arity "not frozen"

echo "specclash-selftest: $checked case(s), $failures failure(s)"
[ "$failures" -eq 0 ] || exit 1
