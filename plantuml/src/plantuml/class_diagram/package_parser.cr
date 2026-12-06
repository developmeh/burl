module PlantUML::ClassDiagram
  # How the class parser reads packages and qualified names (formal-spec 14 G8, S22):
  # split from parser.cr, which is at the arch limit of 500 non-comment lines.
  class Parser
    # The class `name` names, made where it is new (formal-spec 14 T2, G8). A name the
    # separator cuts is from the top: its prefix is its packages, made where new. Any
    # other is the class of that name in the open package, else the first class of that
    # name anywhere, else a new class in the open package. Its key is its package's key
    # and its name; its label its last word.
    private def entity(name : String, number : Int32) : Entity?
      return nil if name.empty?
      words = split(name)
      if words.size > 1
        group = path(words[0...-1], nil, number)
        short = words.last
        key = "#{group}#{KEY_SEP}#{short}"
        return @entities.find(&.name.==(key)) || make(key, short, group, number)
      end
      open = @group_stack.last?
      @entities.find { |x| x.group == open && x.short == name } ||
        @entities.find(&.short.==(name)) ||
        make(open ? "#{open}#{KEY_SEP}#{name}" : name, name, open, number)
    end

    private def make(key : String, label : String, group : String?, number : Int32) : Entity
      @made += 1
      e = Entity.new(key, label, number)
      e.group = group
      e.short = label
      @entities << e
      e
    end

    # `name` cut by the separator, or whole when there is none or it holds none.
    private def split(name : String) : Array(String)
      sep = @separator
      return [name] unless sep && name.includes?(sep)
      name.split(sep).reject(&.empty?)
    end

    # The package whose words are `words` below `base` (nil, the top), each made where
    # new: one per word, or, after `!pragma useIntermediatePackages false`, one for them
    # all, labelled as written (14 G8; c6-w78). Returns its key.
    private def path(words : Array(String), base : String?, number : Int32) : String
      hidden = 0
      unless @intermediate
        hidden = words.size - 1
        words = [words.join(@separator || "")]
      end
      key = base
      words.each do |w|
        parent = key
        key = parent ? "#{parent}#{KEY_SEP}#{w}" : w
        next if @groups.any?(&.key.==(key))
        @made += 1
        grp = Group.new(key, w, parent, number)
        grp.uid = @made
        grp.hidden = hidden
        @groups << grp
      end
      key || raise "a package path with no words"
    end

    # A `package` or `namespace` block's head (14 G8, S20, S21): its package, made below
    # the open one, its label, shape, colour and mark; it is open until its `}`. Returns
    # whether it opened, false when it is refused.
    private def package(m, raw, number) : Bool
      code = m["c1"]? || m["c2"]
      quoted = code.starts_with?('"')
      code = unquote(code)
      label = m["d1"]? || m["d2"]?
      style = "folder"
      if s = m["stereo"]?
        style = s[2...-2].strip.downcase
        return !!gap(number, raw, "a package drawn as a cloud") if style == "cloud"
        return !!gap(number, raw, "a package's stereotype #{s}") unless PACKAGE_STYLES.includes?(style)
      end
      fill = nil
      if c = m["colour"]?
        fill = Render::Colour.parse?(c) || return !!gap(number, raw, "a package colour #{c}")
      end
      if m["kw"].downcase == "namespace" && (m["vis"]? || m["stereo"]? || m["colour"]?)
        return !!gap(number, raw, "a namespace with a mark, a stereotype or a colour")
      end
      words = quoted && label ? [code] : split(code)
      key = path(words, @group_stack.last?, number)
      grp = @groups.find(&.key.==(key)) || raise "a package that was not made"
      if label
        grp.label = label
        grp.plain = false
      end
      grp.style = style
      grp.fill = fill
      grp.visibility = m["vis"]?.try(&.[0])
      @group_stack << key
      true
    end

    # The end a package makes, `PACKAGE_END` and its key, when `name` names a package and
    # no class.
    private def package_end(name : String) : String?
      key = split(name).join(KEY_SEP)
      return nil unless @groups.any?(&.key.==(key))
      return nil if @entities.any? { |e| e.name == key || e.short == name }
      "#{PACKAGE_END}#{key}"
    end

    # A line that opens or closes a block, or sets the separator (14 T4, G8): `together
    # {`, a package's head, another shape with a body (refused by name), their `}`s, and
    # `set separator`. Returns whether it was one.
    private def block(text : String, raw : String, number : Int32) : Bool
      case
      when TOGETHER.matches?(text)
        # One block at the top level is measured (c2-w56); nesting and a second are not.
        if @together || @togethers > 0
          gap(number, raw, @together ? "a together block in a together block" : "a second together block")
        else
          @together = @togethers
          @togethers += 1
        end
      when text == "}" && @together
        @together = nil
      when m = PACKAGE.match(text)
        # A refused head still opens a block, which its `}` closes.
        @packages += 1 unless package(m, raw, number)
      when text == "}" && !@group_stack.empty?
        @group_stack.pop
      when PACKAGE_SHAPE.matches?(text)
        @packages += 1
        gap(number, raw, "a #{text.split(/#{ClassDiagram::WS}+/).first.downcase} with a body")
      when text == "}" && @packages > 0
        @packages -= 1
      when m = SET_SEPARATOR.match(text)
        @separator = m[1].downcase == "none" ? nil : m[1]
      else
        return false
      end
      true
    end
  end
end
