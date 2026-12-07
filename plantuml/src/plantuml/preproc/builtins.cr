require "../render/colour"

module PlantUML::Preproc
  # The builtins, as `tim/builtin` defines them at `149874a`. The 17 the
  # C4 chain calls are implemented (09 S12); every other name 1.2026.8
  # registers is known, so that a call to it is refused by name rather
  # than left in the text as the oracle would not leave it.
  class Builtin < Fn
    def initialize(name, nb_arg, @accepts : Array(Int32), &@body : Context, Memory, Array(Value) -> Value)
      super(name, nb_arg)
    end

    def can_cover?(nb : Int32, named : Set(String)) : Bool
      @accepts.includes?(nb)
    end

    def call(ctx : Context, mem : Memory, args : Array(Value), named : Hash(String, Value)) : Value
      raise Error.new("a call to #{@name} with #{args.size} arguments") unless can_cover?(args.size, named.keys.to_set)
      ctx.called << @name
      @body.call(ctx, mem, args)
    end
  end

  module Builtins
    # The 74 builtins 1.2026.8 registers, in `TContext.addStandardFunctions`'
    # order and with each one's `TFunctionSignature` (name and argument
    # count), read off the jar with `javap -c` (2026-10-16). The sources at
    # `149874a` were first read as 71, missing `%dec2hex`, `%hex2dec` and
    # `%str2json` (burl-ff's PRE-A pass). The order and the counts matter:
    # they place the builtins in the function map whose iteration order
    # picks among overloads (`Functions#find`).
    REGISTERED = [
      {"%false", 0}, {"%true", 0}, {"%backslash", 0}, {"%boolval", 1}, {"%breakline", 0}, {"%call_user_func", 1},
      {"%chr", 1}, {"%darken", 2}, {"%date", 3}, {"%dec2hex", 1}, {"%dirpath", 0}, {"%dollar", 0}, {"%eval", 1}, {"%feature", 1},
      {"%filedate", 0}, {"%file_exists", 1}, {"%filename", 0}, {"%filename_no_extension", 0},
      {"%function_exists", 1}, {"%get_all_stdlib", 1}, {"%get_all_theme", 0}, {"%get_current_theme", 0},
      {"%get_json_keys", 1}, {"%get_json_type", 1}, {"%get_stdlib", 1}, {"%get_variable_value", 1},
      {"%version", 0}, {"%getenv", 1}, {"%hex2dec", 1}, {"%hsl_color", 3}, {"%intval", 1}, {"%invoke_procedure", 1},
      {"%is_dark", 1}, {"%is_light", 1}, {"%json_add", 3}, {"%json_key_exists", 1}, {"%json_merge", 2},
      {"%json_remove", 2}, {"%json_set", 3}, {"%left_align", 0}, {"%lighten", 2}, {"%load_json", 3},
      {"%and", 2}, {"%nand", 2}, {"%nor", 2}, {"%not", 1}, {"%nxor", 2}, {"%or", 2}, {"%xor", 2},
      {"%lower", 1}, {"%mod", 2}, {"%newline", 0}, {"%n", 0}, {"%now", 0}, {"%ord", 1}, {"%percent", 0},
      {"%random", 2}, {"%retrieve_procedure", 1}, {"%reverse_color", 1}, {"%reverse_hsluv_color", 1},
      {"%right_align", 0}, {"%set_variable_value", 2}, {"%size", 1}, {"%splitstr", 3}, {"%splitstr_regex", 2},
      {"%str2json", 1}, {"%string", 1}, {"%strlen", 1}, {"%strpos", 2}, {"%substr", 3}, {"%tab", 0}, {"%upper", 1},
      {"%variable_exists", 1}, {"%xargs", 0},
    ]

    # `Version.versionString()` of the jar the shard's pictures target.
    VERSION = "1.2026.10"

    # `Jaws.BLOCK_E1_NEWLINE` and `Jaws.BLOCK_E1_BREAKLINE`.
    NEWLINE   = '\u{E100}'
    BREAKLINE = '\u{E103}'

    alias Body = Proc(Context, Memory, Array(Value), Value)

    # The 17 the C4 chain calls, with the argument counts each accepts
    # (`canCover`).
    IMPLEMENTED = {
      "%version"            => {[0], Body.new { |_, _, _| Value.str(VERSION) }},
      "%true"               => {[0], Body.new { |_, _, _| Value.int(1) }},
      "%false"              => {[0], Body.new { |_, _, _| Value.int(0) }},
      "%newline"            => {[0], Body.new { |_, _, _| Value.str(NEWLINE.to_s) }},
      "%breakline"          => {[0], Body.new { |_, _, _| Value.str(BREAKLINE.to_s) }},
      "%strlen"             => {[1], Body.new { |_, _, a| Value.int(a[0].to_s.to_utf16.size) }},
      "%strpos"             => {[2], Body.new { |_, _, a| Value.int(Builtins.index16(a[0].to_s, a[1].to_s)) }},
      "%substr"             => {[2, 3], Body.new { |_, _, a| Value.str(Builtins.substr(a)) }},
      "%lower"              => {[1], Body.new { |_, _, a| Value.str(Builtins.lower(a[0].to_s)) }},
      "%intval"             => {[1], Body.new { |_, _, a| Value.int(Builtins.intval(a[0].to_s)) }},
      "%chr"                => {[1], Body.new { |_, _, a| Value.str(Builtins.chr(a[0].int)) }},
      "%splitstr"           => {[2], Body.new { |_, _, a| Value.array(Builtins.splitstr(a[0].to_s, a[1].to_s)) }},
      "%variable_exists"    => {[1], Body.new { |_, m, a| Value.bool(!m.get(a[0].to_s).nil?) }},
      "%function_exists"    => {[1], Body.new { |c, _, a| Value.bool(c.functions.exists?(a[0].to_s)) }},
      "%set_variable_value" => {[2], Body.new { |_, m, a| m.put(a[0].to_s, a[1], :global); Value.str("") }},
      "%get_variable_value" => {[1], Body.new { |_, m, a| m.get(a[0].to_s) || Value.str("") }},
      "%is_dark"            => {[1], Body.new { |_, _, a| Value.bool(Builtins.dark?(a[0].to_s)) }},
    }

    # Every registered builtin, in order: the implemented ones as
    # themselves, every other one refusing by name when called.
    def self.each(& : Fn ->) : Nil
      REGISTERED.each do |(name, nb)|
        if impl = IMPLEMENTED[name]?
          yield implemented(name, nb, impl[0], impl[1])
        else
          yield Builtin.new(name, nb, (0..9).to_a) { |_, _, _| raise Error.new("the preprocessor builtin #{name}") }
        end
      end
    end

    # An implemented builtin. The closure captures a parameter, which is
    # never nil: capturing a local assigned in one branch of `each`'s
    # `if` read as `Body | Nil` once `Functions::BASE` built the table
    # (the full spec binary failed to compile, plan 1354 O1).
    private def self.implemented(name : String, nb : Int32, accepts : Array(Int32), body : Body) : Fn
      Builtin.new(name, nb, accepts) { |c, m, a| body.call(c, m, a) }
    end

    # Java's `String.indexOf`, in UTF-16 units.
    def self.index16(s : String, t : String) : Int32
      a, b = s.to_utf16, t.to_utf16
      return 0 if b.empty?
      (0..a.size - b.size).each { |i| return i if a[i, b.size] == b }
      -1
    end

    # `Substr`: from `pos`, at most `len` units; "" past the end.
    def self.substr(a : Array(Value)) : String
      full = a[0].to_s.to_utf16
      pos = a[1].int
      return "" if pos >= full.size
      raise Error.new("%substr from a negative position") if pos < 0
      r = full[pos..]
      if a.size == 3
        len = a[2].int
        r = r[0, len] if len < r.size && len >= 0
        raise Error.new("%substr with a negative length") if len < 0
      end
      String.from_utf16(r)
    end

    # `String.toLowerCase` for the subset's text: ASCII, and refused where
    # Java's rules could differ from Crystal's.
    def self.lower(s : String) : String
      raise Error.new("%lower on text outside ASCII") unless s.ascii_only?
      s.downcase
    end

    def self.intval(s : String) : Int32
      raise Error.new("%intval of #{s} (Cannot convert #{s} to integer.)") unless s.matches?(/\A[-+]?[0-9]+\z/)
      s.to_i32? || raise Error.new("%intval of #{s} (Cannot convert #{s} to integer.)")
    end

    def self.chr(cp : Int32) : String
      raise Error.new("%chr of #{cp}") if cp < 0 || cp > 0x10FFFF || 0xD800 <= cp <= 0xDFFF
      cp.chr.to_s
    end

    # `StringTokenizer(str, separator)`: every character of `separator`
    # separates, and empty tokens are dropped.
    def self.splitstr(s : String, sep : String) : Array(String)
      delims = sep.chars.to_set
      out = [] of String
      cur = String::Builder.new
      s.each_char do |c|
        if delims.includes?(c)
          t = cur.to_s
          out << t unless t.empty?
          cur = String::Builder.new
        else
          cur << c
        end
      end
      t = cur.to_s
      out << t unless t.empty?
      out
    end

    # `HColorSimple.isDark`: grey `(299 R + 587 G + 114 B) / 1000` below
    # 128, for a colour written as hex (1, 3, 6 or 8 digits, after an
    # optional `#`) or as a name `Render::Colour::NAMES` holds, in any case
    # and with or without the `#` (all 154 names equal the jar's answer on
    # their hex, 2026-11-08, 12 S29). `transparent`, `background` and
    # `automatic` are dark (1.2026.8 answers 1 for each). A gradient and a
    # value that is no colour are refused by name: the jar answers 1 for
    # `red-blue` and errors on the rest, and the first is not read here.
    def self.dark?(s : String) : Bool
      h = s.lchop('#')
      return true if {"transparent", "background", "automatic"}.includes?(h.downcase)
      if hex = PlantUML::Render::Colour::NAMES[h.downcase]?
        h = hex.lchop('#')
      end
      rgb = case h.size
            when 1 then h.to_i?(16, prefix: false).try { |d| {d * 17, d * 17, d * 17} }
            when 3 then h.matches?(/\A[0-9a-fA-F]{3}\z/) ? {h[0].to_i(16) * 17, h[1].to_i(16) * 17, h[2].to_i(16) * 17} : nil
            when 6, 8
              h.matches?(/\A[0-9a-fA-F]+\z/) ? {h[0, 2].to_i(16), h[2, 2].to_i(16), h[4, 2].to_i(16)} : nil
            end
      r, g, b = rgb || raise Error.new(s.matches?(/[-\/]/) ? "%is_dark of a gradient (#{s})" : "%is_dark of a value that is no colour (#{s})")
      (r * 299 + g * 587 + b * 114) // 1000 < 128
    end
  end
end
