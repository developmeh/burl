require "./code_mask"
require "../operator_set"

module Muta
  module Sites
    # One mutation site: `path:line:OPERATOR:token`, where the k-th
    # qualifying occurrence of a token on its line (k >= 2) is `tok#k`.
    # This id is frozen: a survivors file and a decisions file key on it.
    record Site, path : String, line : Int32, op : String, token : String do
      def to_s(io : IO) : Nil
        io << path << ':' << line << ':' << op << ':' << token
      end

      # The bare token and which qualifying occurrence it names.
      def occurrence : {String, Int32}
        if m = token.match(/\A(.*)#(\d+)\z/)
          {m[1], m[2].to_i}
        else
          {token, 1}
        end
      end

      def self.parse(text : String) : Site
        m = text.match(/\A(.+):(\d+):([A-Z_]+):(\S+)\z/) ||
            raise ArgumentError.new("not a site (path:line:OPERATOR:token): #{text.inspect}")
        new(m[1], m[2].to_i, m[3], m[4])
      end
    end

    # Operator set v1 (`OPERATOR_SET`): which tokens are sites, and what
    # each becomes. The qualifying rules are mutation/mask.awk's `mk_find`,
    # ported unchanged, so the only difference from the bash tool is which
    # bytes count as code.
    module Operators
      TOKENS = [
        {"<=", "CMP_BOUNDARY"}, {">=", "CMP_BOUNDARY"},
        {"==", "CMP_NEGATE"}, {"!=", "CMP_NEGATE"},
        {"<", "CMP_BOUNDARY"}, {">", "CMP_BOUNDARY"},
        {"&&", "BOOL_CONNECTOR"}, {"||", "BOOL_CONNECTOR"},
        {"unless", "COND_INVERT"}, {"if", "COND_INVERT"},
        {"true", "BOOL_LITERAL"}, {"false", "BOOL_LITERAL"},
      ]

      REPLACEMENT = {
        "<=" => "<", ">=" => ">", "<" => "<=", ">" => ">=",
        "==" => "!=", "!=" => "==", "&&" => "||", "||" => "&&",
        "if" => "unless", "unless" => "if", "true" => "false", "false" => "true",
      }

      WORDS = %w(if unless true false)

      # An operator definition (`def <=`, `def ==`) names a method; its
      # token is not a comparison.
      def self.skipped?(raw : String) : Bool
        raw.matches?(/^[ \t]*(private +|protected +)?(def|macro) +(self\.)?[<>=!\[]/)
      end

      # The byte column (from 1) of the `want`-th qualifying occurrence of
      # `tok` in the masked line, or nil. A symbol token does not qualify
      # inside a longer operator (`<=>`, `<<`, `=>`, `->`, `===`, `||=`); a
      # word does not qualify inside a longer word, after `.`, `:` or `@`,
      # or before `?` or `!`; and the `<` of `class X < Y` is inheritance.
      def self.find(mask : String, raw : String, tok : String, want : Int32) : Int32?
        return nil if skipped?(raw)
        m = mask.to_slice
        t = tok.to_slice
        n = m.size
        len = t.size
        seen = 0
        inheritance = tok == "<" && raw.matches?(/^[ \t]*(private +)?(abstract +)?(class|struct) +[A-Z]/)
        i = 0
        while i <= n - len
          if m[i, len] == t
            before = i == 0 ? ' '.ord : m[i - 1]
            after = i + len < n ? m[i + len] : ' '.ord
            if WORDS.includes?(tok)
              qualifies = !word_byte?(before, ".:@") && !word_byte?(after, "?!")
            else
              qualifies = !"<>=!".to_slice.includes?(before) && !"<>=".to_slice.includes?(after) &&
                          !(tok == ">" && before == '-'.ord)
            end
            if qualifies
              if inheritance
                inheritance = false
              else
                seen += 1
                return i + 1 if seen == want
              end
            end
          end
          i += 1
        end
        nil
      end

      def self.count(mask : String, raw : String, tok : String) : Int32
        k = 0
        while find(mask, raw, tok, k + 1)
          k += 1
        end
        k
      end

      private def self.word_byte?(b, extra : String) : Bool
        c = b.to_u8
        ('A'.ord <= c <= 'Z'.ord) || ('a'.ord <= c <= 'z'.ord) || ('0'.ord <= c <= '9'.ord) ||
          c == '_'.ord || extra.to_slice.includes?(c)
      end
    end

    # The sites of one file, in the bash tool's order: per line,
    # NUM_LITERAL, then each operator token in `Operators::TOKENS` order
    # with its occurrences left to right, then EARLY_EXIT.
    module Finder
      # NUM_LITERAL only on a screaming-snake constant's integer value.
      # Indices, bit widths and comparison bounds yield noise mutants, and a
      # bound is already a CMP_BOUNDARY site (mutation/sites.awk).
      CONST_INT  = /^[ \t]*[A-Z][A-Z0-9_]*[ \t]*=[ \t]*-?[0-9]/
      EARLY_EXIT = /^[ \t]*(return|next|break)([ \t]|$)/

      def self.sites(path : String, source : String, flags : Flags = Flags.new) : Array(Site)
        sites(path, CodeMask.build(source, flags, path))
      end

      def self.sites(path : String, mask : CodeMask) : Array(Site)
        into = [] of Site
        mask.lines.each_with_index do |raw, i|
          line_sites(path, i + 1, mask.masks[i], raw, into)
        end
        into
      end

      def self.line_sites(path : String, line : Int32, m : String, raw : String, into : Array(Site)) : Nil
        into << Site.new(path, line, "NUM_LITERAL", "const") if m.matches?(CONST_INT)
        Operators::TOKENS.each do |(tok, op)|
          Operators.count(m, raw, tok).times do |k|
            into << Site.new(path, line, op, k == 0 ? tok : "#{tok}##{k + 1}")
          end
        end
        into << Site.new(path, line, "EARLY_EXIT", "guard") if m.matches?(EARLY_EXIT)
      end
    end
  end
end
