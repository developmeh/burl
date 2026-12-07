module PlantUML::ClassDiagram
  # How the class parser reads circles, diamonds, lollipops, association classes and links
  # between members (formal-spec 14 G10; plan 2216 C9): split from parser.cr, which is
  # near the arch limit of 500 non-comment lines.
  class Parser
    # `circle a`, `() a`, `diamond d` and `<> d`: a name alone (`CommandCreateClass`'s
    # TYPE; anything more on the line is refused by name).
    SMALL     = /\A(?<kw>circle|\(\)|diamond|<>)#{ClassDiagram::WS}+(?<name>[\p{L}\p{N}_$.]+|"[^"]+")\z/i
    SMALL_ANY = /\A(?:circle|diamond|\(\)|<>)(?=#{ClassDiagram::WS}|\z)/i
    # `bar ()- foo` and `foo -() bar` (`CommandLinkLollipop`): the lollipop is a new leaf
    # named by the other side, drawn with the first name; `(` or `)` twice is half of one.
    LOLLI_FIRST = /\A(?<lol>#{ClassDiagram::NAME})#{ClassDiagram::WS}*(?<kind>[()]\))(?<body>[-=.]+)#{ClassDiagram::WS}*(?<cls>#{ClassDiagram::NAME})#{ClassDiagram::WS}*(?<rest>:.*)?\z/
    LOLLI_LAST  = /\A(?<cls>#{ClassDiagram::NAME})#{ClassDiagram::WS}*(?<body>[-=.]+)(?<kind>\([()])#{ClassDiagram::WS}*(?<lol>#{ClassDiagram::NAME})#{ClassDiagram::WS}*(?<rest>:.*)?\z/
    # `(A, B) .. C` and `C .. (A, B)` (`CommandLinkClass`, an association class).
    PAIR       = %q(\(\s*(?<a>[\p{L}\p{N}_$.]+|"[^"]+")\s*,\s*(?<b>[\p{L}\p{N}_$.]+|"[^"]+")\s*\))
    ASSOC_TO   = /\A#{PAIR}\s*(?<body>[-=.]+)\s*(?<c>#{ClassDiagram::NAME})\s*(?<rest>:.*)?\z/
    ASSOC_FROM = /\A(?<c>#{ClassDiagram::NAME})\s*(?<body>[-=.]+)\s*#{PAIR}\s*(?<rest>:.*)?\z/
    ASSOC_ANY  = /\A\(\s*[^()]+,[^()]+\)|\(\s*[^()]+,[^()]+\)\s*(?::.*)?\z/

    # A circle or diamond, a lollipop link, an association class or a link between members:
    # true when `text` was one (drawn or refused), false otherwise.
    private def shapes(text : String, raw : String, number : Int32) : Bool
      if m = SMALL.match(text)
        small(m, raw, number)
      elsif SMALL_ANY.matches?(text) && !LINK.matches?(text)
        gap(number, raw, "a #{text.split(/#{ClassDiagram::WS}+/).first.downcase} with more than a name")
      elsif m = LOLLI_FIRST.match(text) || LOLLI_LAST.match(text)
        lollipop(m, raw, number)
      elsif m = ASSOC_TO.match(text) || ASSOC_FROM.match(text)
        association(m, ASSOC_TO.matches?(text), raw, number)
      elsif ASSOC_ANY.matches?(text)
        gap(number, raw, "an association class written another way")
      elsif @separator != "::" && (ported = ports_of(text))
        member_link(ported, raw, number)
      elsif @separator != "::" && text =~ /\A#{ClassDiagram::NAME}::/
        gap(number, raw, "a link to a class's member written another way")
      else
        return false
      end
      true
    end

    private def small(m, raw, number) : Nil
      name = unquote(m["name"])
      return gap(number, raw, "a dotted #{m["kw"]} name") if name.includes?('.')
      kind = m["kw"].in?("()") || m["kw"].downcase == "circle" ? "circle" : "diamond"
      if (e = @entities.find(&.short.==(name))) && e.kind != kind
        return gap(number, raw, "a #{kind} named as another element")
      end
      e = entity(name, number) || return
      e.kind = kind
    end

    # The lollipop as `CommandLinkLollipop` makes it: a new leaf after the class it hangs
    # on, a plain link of the body's length, one more when the class has another
    # lollipop on a link of length 1 already.
    private def lollipop(m, raw, number) : Nil
      return gap(number, raw, "a half lollipop") if m["kind"][0] == m["kind"][1]
      return gap(number, raw, "a lollipop link's label") if m["rest"]?
      cls = @entities.find(&.short.==(unquote(m["cls"]))) || return gap(number, raw, "a lollipop on no class")
      @made += 1
      lol = make("#{cls.name}lol#{@made}", unquote(m["lol"]), cls.group, number)
      lol.kind = "lollipop"
      length = m["body"].size
      if length == 1 && @links.count { |l| l.length == 1 && {l.from, l.to}.includes?(cls.name) && lollipop?({l.from, l.to}) } > 1
        length += 1
      end
      dash = m["body"].includes?('.') ? [7.0, 7.0] : nil
      a, b = LOLLI_FIRST.matches?(m[0]) ? {lol.name, cls.name} : {cls.name, lol.name}
      @links << Link.new(a, b, "", "", length, nil, nil, number, UNSET_LINE, 1.0, dash, false, ClassDiagram::INK)
    end

    private def lollipop?(ends : {String, String}) : Bool
      ends.any? { |n| @entities.find(&.name.==(n)).try(&.kind.==("lollipop")) }
    end

    # `(A, B) .. C` (`AbstractClassOrObjectDiagram.Association.createNew`): the link A-B,
    # or a plain one of length 2 when there is none, gives way to A-point (its label and
    # A's cardinality) and point-B (B's), each its length; then point-C (or C-point for
    # `C .. (A, B)`), of length 2 when A-B was of length 1, else 1.
    private def association(m, to : Bool, raw : String, number : Int32) : Nil
      return gap(number, raw, "an association class link's label") if m["rest"]?
      a = entity(unquote(m["a"]), number) || return
      b = entity(unquote(m["b"]), number) || return
      c = entity(unquote(m["c"]), number) || return
      return gap(number, raw, "an association class on a link to itself") if a == b
      return gap(number, raw, "a second association class on one pair") if @entities.any? { |e| e.kind == "point" && e.pair == {a.name, b.name} }
      found = @links.index { |l| {l.from, l.to} == {a.name, b.name} || {l.from, l.to} == {b.name, a.name} }
      existing = found.try { |i| @links.delete_at(i) }
      if existing && (existing.decor1 != "" || existing.decor2 != "" || existing.direction || existing.role1 || existing.role2 || existing.qual1 || existing.qual2)
        return gap(number, raw, "an association class on a link with an arrow head, a direction, a role or a qualifier")
      end
      @made += 1
      point = make("#{NOTE_KEY}apoint#{@made}", "", a.group == b.group ? a.group : nil, number)
      point.kind = "point"
      point.pair = {a.name, b.name}
      len = existing.try(&.length) || 2
      e1, e2 = existing ? {existing.from, existing.to} : {a.name, b.name}
      plain = ->(x : String, y : String, card1 : String?, card2 : String?, label : String?) do
        Link.new(x, y, "", "", len, nil, label, number, existing.try(&.colour) || UNSET_LINE, existing.try(&.width) || 1.0,
          existing.try(&.dash), false, existing.try(&.text_colour) || ClassDiagram::INK, card1: card1, card2: card2)
      end
      @links << plain.call(e1, point.name, existing.try(&.card1), nil, existing.try(&.label))
      @links << plain.call(point.name, e2, nil, existing.try(&.card2), nil)
      length = len == 1 ? 2 : 1
      dash = m["body"].includes?('.') ? [7.0, 7.0] : nil
      x, y = to ? {point.name, c.name} : {c.name, point.name}
      @links << Link.new(x, y, "", "", length, nil, nil, number, UNSET_LINE, 1.0, dash, false, ClassDiagram::INK)
    end

    # `Foo::field1 --> Bar::field3`: the link, with each end's member as its port
    # (`Ports.encodePortNameToId`: `p` and the md5 of the member as written).
    private def member_link(ported : {Regex::MatchData, String?, String?}, raw : String, number : Int32) : Nil
      lm, p1, p2 = ported
      before = @links.size
      link(lm, raw, number)
      return if @links.size == before
      @links[-1] = @links[-1].copy_with(port1: p1, port2: p2)
    end

    # A link line with `::member` after either end: the link's match without them, and
    # each end's member; nil when there is none, or the rest is no link.
    private def ports_of(text : String) : {Regex::MatchData, String?, String?}?
      plain = text
      p1 = nil
      if m = /\A(?<n>#{ClassDiagram::NAME})::(?<m>[\p{L}\p{N}_$]+)/.match(text)
        p1 = m["m"]
        plain = m["n"] + text[m[0].size..]
      end
      p2 = nil
      if m = /(?<=[\p{L}\p{N}_$"])::(?<m>[\p{L}\p{N}_$]+)(?=\s*(?::.*)?\z)/.match(plain)
        p2 = m["m"]
        plain = plain[0, m.begin(0)] + plain[m.end(0)..]
      end
      return nil unless p1 || p2
      LINK.match(plain).try { |lm| {lm, p1, p2} }
    end
  end
end
