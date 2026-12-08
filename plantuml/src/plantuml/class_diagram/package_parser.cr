module PlantUML::ClassDiagram
  # How the class parser reads packages and qualified names (formal-spec 14 G8, S22):
  # split from parser.cr, which is at the arch limit of 500 non-comment lines.
  class Parser
    # The class `name` names, made where it is new (formal-spec 14 T2, G8;
    # `CucaDiagram.quarkInContextSafe`, a00eddaf; c8d-names). A name that starts with the
    # separator is from the top. A name the separator cuts is from the top when its first
    # word names something at the top, else from the open package; its prefix is its
    # packages, made where new. A bare name, where `reuse` (a link, a member line, a
    # note; not a declaration or `extends`), is the one class of that name when exactly
    # one class or package has it; else it is the class of that name in the open package,
    # made there when new. With no separator, the first class of the name anywhere. Its
    # key is its package's key and its name; its label its last word.
    private def entity(name : String, number : Int32, reuse : Bool = true) : Entity?
      return nil if name.empty?
      open = @group_stack.last?
      sep = @separator || return @entities.find(&.short.==(name)) || place(name, open, number)
      top = name.starts_with?(sep)
      words = split(top ? name[sep.size..] : name)
      return nil if words.empty?
      if words.size > 1
        if !top && @entities.any? { |x| x.group.nil? && x.short == words[0] } && !@groups.any?(&.key.==(words[0]))
          # The jar's "Not a package" error.
          gap(number, "", "a dotted name under the class #{words[0]}")
          return nil
        end
        base = top || @groups.any?(&.key.==(words[0])) ? nil : open
        return place(words.last, path(words[0...-1], base, number), number)
      end
      short = words[0]
      if !top && reuse && named(short) == 1
        @entities.find(&.short.==(short)).try { |one| return one }
      end
      place(short, top ? nil : open, number)
    end

    # The class `short` in the package `group` (nil, the top), made there when new.
    private def place(short : String, group : String?, number : Int32) : Entity
      key = group ? "#{group}#{KEY_SEP}#{short}" : short
      @entities.find(&.name.==(key)) || make(key, short, group, number)
    end

    # How many classes and packages are called `short` (`Plasma.countByName`).
    private def named(short : String) : Int32
      @entities.count(&.short.==(short)) + @groups.count { |grp| grp.key.split(KEY_SEP).last == short }
    end

    # A link whose first end is `.Name`, a class named from the top (c8d-ns-top). With
    # another separator the dot is no separator, and that reading is unmeasured.
    private def top_link(m, text, raw, number) : Nil
      if @separator == "."
        link(m, raw, number, top: true)
      else
        gap(number, raw, "a name from the top (#{text.split(/#{ClassDiagram::WS}+/).first})")
      end
    end

    private def make(key : String, label : String, group : String?, number : Int32) : Entity
      @made += 1
      e = Entity.new(key, label, number)
      e.uid = @entities.size + @links.size + @groups.size + 1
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
    # `deferred`: a `package a.b {` line, whose `a` takes no number then (`gotoGroup` makes
    # only `a.b`; c8-w42: `foo1.foo2` is `zaent0001`). Its number is given after every
    # other, in `read_frame`.
    private def path(words : Array(String), base : String?, number : Int32, deferred : Bool = false) : String
      hidden = 0
      unless @intermediate
        hidden = words.size - 1
        words = [words.join(@separator || "")]
      end
      key = base
      words.each_with_index do |w, i|
        parent = key
        key = parent ? "#{parent}#{KEY_SEP}#{w}" : w
        next if @groups.any?(&.key.==(key))
        grp = Group.new(key, w, parent, number)
        if deferred && i < words.size - 1
          @deferred << grp
        else
          @made += 1
          grp.uid = @made
        end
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
        fill = Render::Colour.parse?(c) || return !!gap(number, raw, "a package color #{c}")
      end
      if m["kw"].downcase == "namespace" && (m["vis"]? || m["stereo"]?)
        return !!gap(number, raw, "a namespace with a mark or a stereotype")
      end
      words = quoted && label ? [code] : split(code)
      key = path(words, @group_stack.last?, number, deferred: true)
      grp = @groups.find(&.key.==(key)) || raise "a package that was not made"
      if label
        grp.label = label
        grp.plain = false
      end
      grp.style = style
      grp.shaped = !m["stereo"]?.nil?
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

module PlantUML::ClassDiagram
  class Parser
    # The numbers of the packages a `package a.b {` line made on its way (`path`), after
    # every other. A link that ends on one is refused by name: when the jar numbers it is
    # unmeasured (14 S22).
    private def number_deferred : Nil
      @deferred.each do |grp|
        @made += 1
        grp.uid = @made
        if l = @links.find { |k| {k.from, k.to}.includes?("#{PACKAGE_END}#{grp.key}") }
          gap(l.line_number, "", "a link to a package made by a dotted package name")
        end
      end
    end

    # `packageStyle` shapes the packages made after it (`USymbols.fromString` at the
    # `package` line); one written after a package is refused by name (14 S26).
    private def check_package_style : Nil
      style = @elements.reverse_each.find { |e| e.is_a?(PlantUML::Skinparam) && PlantUML::Skinparam.normalize(e.key) == "packagestyle" }
      return unless style
      if @groups.any? { |grp| grp.line_number < style.line_number }
        gap(style.line_number, style.as(PlantUML::Skinparam).source, "skinparam packageStyle after a package")
      end
    end
  end
end
