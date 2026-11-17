module PlantUML::Preproc
  # A plain line's expansion, `TContext.applyFunctionsAndVariables`: the
  # half of `Context` that rewrites text rather than running lines.
  class Context
    # ---- expansion -------------------------------------------------------

    # `s` with every call and variable expanded, or nil when a procedure
    # call took the line over (its lines are in the result already).
    def apply(mem : Memory, s : String) : String?
      chars = s.chars
      out = String::Builder.new
      i = 0
      while i < chars.size
        if fname = function_at(chars, i)
          call = Call.new(chars[i..].join, @functions.unquoted?(fname))
          call.analyze(self, mem)
          fn = @functions.find(fname, call.values.size, call.named.keys.to_set) ||
               raise Error.new("a preprocessor call to an unknown function (Function not found #{fname})")
          if fn.procedure?
            @pending_add = out.to_s
            fn.run(self, mem, call.values, call.named)
            i += call.position
            rest = chars[i..].join
            unless rest.empty?
              last = @result.pop? || raise Error.new("a procedure call with text after it and nothing before (Fatal parsing error)")
              @result << Line.new(last.text + rest, last.origin)
            end
            return nil
          end
          out << fn.call(self, mem, call.values, call.named).to_s
          i += call.position
        elsif name = variable_at(mem, chars, i)
          text = out.to_s
          out = String::Builder.new(text.ends_with?("##") ? text[0...-2] : text)
          v = mem.get(name) || raise Error.new("a preprocessor variable that vanished (#{name})")
          i += name.size
          raise Error.new("JSON access in a preprocessor variable (#{name})") if v.json? && chars[i]?.in?('.', '[')
          out << v.to_s
          i += 2 if i + 1 < chars.size && chars[i] == '#' && chars[i + 1] == '#'
        else
          out << chars[i]
          i += 1
        end
      end
      out.to_s
    end

    private def after_letter?(chars : Array(Char), pos : Int32) : Bool
      pos > 0 && Preproc.name_part?(chars[pos - 1]) && !(pos > 1 && chars[pos - 2] == '\\' && chars[pos - 1] == 'n')
    end

    # `getFunctionNameAt`: the longest known `name(` at `pos`, not just
    # after a letter unless it starts with `%` or `$`.
    private def function_at(chars : Array(Char), pos : Int32) : String?
      return nil if after_letter?(chars, pos) && chars[pos] != '%' && chars[pos] != '$'
      found = @functions.longest_call(chars, pos)
      found.empty? ? nil : found
    end

    # `VariableManager.getVarnameAt`.
    private def variable_at(mem : Memory, chars : Array(Char), pos : Int32) : String?
      return nil if after_letter?(chars, pos) && chars[pos] != '$'
      name = mem.longest_name(chars, pos)
      return nil if name.empty?
      return name if pos + name.size == chars.size || !Preproc.name_part?(chars[pos + name.size])
      nil
    end

    # ---- variables and calls, for expressions -------------------------

    # `TContext.withStoredSpelling` (@ a00eddaf, 1.2026.10): `foo.y` or
    # `foo[0]` may name the variable stored as `$foo`, or the opposite, and
    # the text replacement knows only the stored spelling, so the root is
    # respelled to it first. Measured 2026-11-17 by burl-support: `!$foo =
    # "x"` then `!$r = foo.y` reads `x.y` on 1.2026.10 (`foo.y` on 1.2026.8;
    # plan 1354 M5c).
    private def stored_spelling(mem : Memory, name : String) : String
      stop = name.index(/[.\[]/) || name.size
      root = name[0, stop]
      return name if mem.get(root).nil? || mem.longest_name(root.chars, 0) == root
      other = Memory.other_spelling(root)
      return name unless other && mem.longest_name(other.chars, 0) == other
      other + name[stop..]
    end

    # `asKnowledge().getVariable`: a name holding `.` or `[` is expanded
    # and read as JSON, or as the string it expands to when it is not JSON
    # (`1.5` reads as the token `1`, then `.5`, which is the string `.5`).
    def variable(name : String, mem : Memory) : Value?
      return mem.get(name) unless name.includes?('.') || name.includes?('[')
      text = apply(mem, stored_spelling(mem, name)) || raise Error.new("a procedure call in a preprocessor name (#{name})")
      json = JSON.parse(text) rescue nil
      return Value.str(text) unless json
      return Value.str(json.as_s) if json.as_s?
      if a = json.as_a?
        return Value.array(a.map { |x| x.as_s? || raise Error.new("JSON data in a preprocessor expression (#{name})") })
      end
      raise Error.new("JSON data in a preprocessor expression (#{name})")
    end

    # A call inside an expression: by name and positional count, named
    # arguments not counted (`ReversePolishInterpretor`).
    def call(name : String, args : Array(Value), named : Hash(String, Value), mem : Memory, expression : Bool) : Value
      fn = @functions.find(name, args.size, Set(String).new) ||
           raise Error.new("a preprocessor call to an unknown function (Unknown built-in function #{name})")
      fn.call(self, mem, args, named)
    end
  end
end
