# The attribute vocabulary: what a value may be, and a key/value list
# that keeps its insertion order.
#
# **SIGNAL-AGNOSTIC** (ADR-0044 §8). A metrics or logs exporter carries
# attributes on exactly these terms, so nothing in this file knows the
# word "span".
#
# **And nothing here knows what OTLP JSON looks like.** No `to_json`, no
# `"stringValue"`, no lowerCamelCase. The encoder is a separate file
# precisely so that the type a hundred call sites touch does not have to
# be rewritten the day we grow a protobuf encoder beside the JSON one.
# This file is the vocabulary; the wire format is somebody else's.
module Burl
  module OTel
    # What OTLP calls an `AnyValue`, minus the two members burl has no
    # use for: `bytes` (nothing here measures an opaque blob) and
    # `kvlist` (a nested map, which every backend flattens on arrival
    # anyway).
    #
    # The recursion is OTLP's own -- an `ArrayValue` holds `AnyValue`s,
    # not scalars -- and it costs nothing to allow, because the encoder
    # has to walk the array either way.
    alias AttributeValue = String | Bool | Int64 | Float64 | Array(AttributeValue)

    # A key/value list in insertion order.
    #
    # Built with the hash-literal form, which is the shape a call site
    # wants:
    #
    # ```
    # attrs = Burl::OTel::Attributes{"burl.db.page_count" => 512, "burl.db.wal" => true}
    # ```
    #
    # ## Why the setter is four overloads and not one union
    #
    # Measured 2026-09-23 with crystal 1.19.1: a single
    # `def []=(key : String, value : AttributeValue)` makes
    # `attrs["n"] = 1` fail to compile with *"ambiguous call, implicit
    # cast of 1 matches all of Float64, Int64"*. Every call site would
    # have to write `1_i64`, and the first one that forgot would be a
    # compile error in burl rather than here. So `Int` and `Float` get
    # their own arms and do the widening themselves.
    #
    # All four funnel into `#store`, which is the single point a
    # discarding subclass has to override.
    class Attributes
      # Insertion order is Crystal's `Hash` guarantee, and re-assigning
      # an existing key keeps that key's original position rather than
      # moving it to the end (measured, and asserted in the spec).
      #
      # Order matters because a person reads these in a trace viewer and
      # a golden of an encoded body would otherwise move whenever the
      # hash seed did. Uniqueness matters because OTLP says a key MUST
      # NOT repeat within one attribute list; a `Hash` gives both for
      # free, and an `Array` of pairs would give neither.
      @pairs = {} of String => AttributeValue

      def initialize
      end

      # The shared instance that throws away everything written to it.
      #
      # This is what `Span.noop` hands out, so that a call site writing
      # attributes inside a disabled tracer's block neither allocates a
      # list nor grows one for the life of the process. It is
      # signal-agnostic on purpose: a disabled metrics recorder wants
      # the identical object.
      class_getter discard : Attributes = Discard.new

      def []=(key : String, value : String | Bool) : Nil
        store(key, value)
      end

      # Any Crystal integer, widened. `Int64` is OTLP's only integer.
      def []=(key : String, value : Int) : Nil
        store(key, value.to_i64)
      end

      # Any Crystal float, widened. `Float64` is OTLP's only double.
      def []=(key : String, value : Float) : Nil
        store(key, value.to_f64)
      end

      def []=(key : String, value : Array(AttributeValue)) : Nil
        store(key, value)
      end

      # Crystal's convention, kept rather than collapsed into one
      # nil-returning reader: `[]` raising is what turns a typo in a
      # key into a failing example instead of a silent `nil` that
      # compares equal to an absent attribute.
      def [](key : String) : AttributeValue
        @pairs[key]
      end

      def []?(key : String) : AttributeValue?
        @pairs[key]?
      end

      def has_key?(key : String) : Bool
        @pairs.has_key?(key)
      end

      def size : Int32
        @pairs.size
      end

      def empty? : Bool
        @pairs.empty?
      end

      def keys : Array(String)
        @pairs.keys
      end

      # In insertion order, which is what the encoder emits.
      def each(& : String, AttributeValue ->) : Nil
        @pairs.each { |key, value| yield key, value }
      end

      # Copies `other` over this list, later writes winning. Used to lay
      # environment-supplied resource attributes over defaults, which is
      # the whole of ADR-0044 §6's precedence rule.
      def merge!(other : Attributes) : Nil
        other.each { |key, value| store(key, value) }
      end

      # The one write. A subclass that wants to ignore writes overrides
      # this and nothing else.
      protected def store(key : String, value : AttributeValue) : Nil
        @pairs[key] = value
      end

      # :nodoc:
      #
      # Not a general-purpose null object -- it is `Attributes.discard`
      # and there is deliberately one of it. A second instance would be
      # an allocation on a path whose entire reason for existing is that
      # it allocates nothing.
      private class Discard < Attributes
        protected def store(key : String, value : AttributeValue) : Nil
        end
      end
    end
  end
end
