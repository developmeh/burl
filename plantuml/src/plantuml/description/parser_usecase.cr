module PlantUML::Description
  # Actors and use cases in a plain diagram (12 G10, S51 to S54): the lines
  # that declare them, and the hand-off's test for one. The rest of the
  # plain reading, the links and their ends, is in parser.cr.
  class Parser < PlantUML::Parser
    # An actor and a use case (12 G10, S51, S52). `actor X`, `actor :L: as
    # a`, `:L:`, `:L: as a`, and `"L" as a` with no keyword, are actors;
    # `usecase X`, `usecase (L) as a`, `(L)`, `(L) as a` or `as (a)`, and
    # `"L" as (a)` use cases. A keyword's name may come first and its quoted
    # label after `as` (use-case-diagram-07's `usecase alias2 as
    # "description2"`).
    ACTOR_KW     = /\Aactor#{WS}+(?:([\p{L}\p{N}_.]+)|:([^:]+):|"([^"]*)")(?:#{WS}+as#{WS}+(?:([\p{L}\p{N}_]+)|"([^"]*)"))?\z/i
    COLON_ACTOR  = /\A:([^:]+):(?:#{WS}+as#{WS}+([\p{L}\p{N}_]+))?\z/
    QUOTED_ACTOR = /\A"([^"]+)"#{WS}+as#{WS}+([\p{L}\p{N}_]+)\z/
    USECASE_KW   = /\Ausecase#{WS}+(?:([\p{L}\p{N}_.]+)|\(([^()]+)\)|"([^"]*)")(?:#{WS}+as#{WS}+(?:([\p{L}\p{N}_]+)|"([^"]*)"))?\z/i
    PAREN_UC     = /\A\(([^()]+)\)(?:#{WS}+as#{WS}+(?:\(([^()]+)\)|([\p{L}\p{N}_]+)))?\z/
    QUOTED_UC    = /\A"([^"]+)"#{WS}+as#{WS}+\(([^()]+)\)\z/
    # A name and its stereotypes alone, an actor (12 G10; w01, w02), but
    # never `hide`, `show`, `remove` or `restore`: `hide <<s>>` is G7's
    # filter.
    NOT_FILTER = %q((?!(?i:hide|show|remove|restore)(?![\p{L}\p{N}_.])))
    BARE_NAME  = /\A#{NOT_FILTER}([\p{L}\p{N}_.]+)\z/

    # U1b's forms (12 G10, S53, S54): a business `/` after the keyword or
    # the closing `:` or `)`, and a decoration, stereotypes then a color,
    # at the line's end.
    BUSINESS_KW  = /\A(actor|usecase)\//i
    BUSINESS_END = /\A(:[^:]+:|\([^()]+\))\//
    DECORATION   = /\A(.*?)((?:#{WS}*<<[^<>]*>>)*)(?:#{WS}+(#[\p{L}\p{N}][^ \t]*))?\z/
    # Any line with a business mark or a decoration: one that reads as no
    # form above is refused by name.
    UC_BUSINESS  = /\A(?:(?:actor|usecase)\/|(?::[^:]+:|\([^()]+\))\/)/i
    UC_DECORATED = /\A(?:(?:actor|usecase)#{WS}+[^<#]*|:[^:]+:[^<#]*|\([^()]+\)[^<#]*)(?:<<|#[\p{L}\p{N}])/i
    # The `actor` lines the sequence grammar has no reading of (w05, w09),
    # and a name with whole stereotypes to the line's end, a color allowed
    # after them (use-case-diagram-13; x01, x03). A name then `<<` and
    # anything else is the sequence parse's (`A <<->(5)] : m`, an error to
    # the jar too; x02).
    ACTOR_BUSINESS = /\Aactor\//i
    ACTOR_PAINTED  = /\Aactor#{WS}.*#[\p{L}\p{N}][^ \t;]*;/i
    BARE_DECORATED = /\A#{NOT_FILTER}[\p{L}\p{N}_.]+(?:#{WS}*<<[^<>]*>>)+(?:#{WS}+#[\p{L}\p{N}][^ \t]*)?\z/

    # A line taken apart (12 G10): what is left to read, whether it was a
    # business form, its stereotypes, and its color as written.
    def self.undecorated(s : String) : {String, Bool, String, String?}
      m = DECORATION.match!(s)
      core, stereos, color = m[1], m[2], m[3]?
      business = false
      if b = BUSINESS_KW.match(core)
        core, business = "#{b[1]}#{core[b[0].size..]}", true
      elsif b = BUSINESS_END.match(core)
        core, business = "#{b[1]}#{core[b[0].size..]}", true
      end
      {core, business, stereos, color}
    end

    # Whether a line is an actor's or a use case's (12 G10): the hand-off
    # takes a source whose first catch-all is one, and a link from or to a
    # `:L:` or a `(L)`. `actor X` alone is a sequence participant, and no
    # catch-all.
    #
    # A business form or a decorated one hands over too, but one beginning
    # `actor` only when the sequence grammar has no reading of it: `actor/`
    # and a color going on past its first part (w05, w09). `actor B #red`
    # and `actor A <<s>>` are sequence participants (w10).
    def self.usecase_line?(s : String) : Bool
      return true if COLON_ACTOR.matches?(s) || QUOTED_ACTOR.matches?(s) || USECASE_KW.matches?(s) ||
                     PAREN_UC.matches?(s) || QUOTED_UC.matches?(s)
      return true if (UC_BUSINESS.matches?(s) || UC_DECORATED.matches?(s)) && !s.downcase.starts_with?("actor")
      return true if ACTOR_BUSINESS.matches?(s) || ACTOR_PAINTED.matches?(s) || BARE_DECORATED.matches?(s)
      PLAIN_LINK.match(s).try { |m| usecase_end?(m[1]) || usecase_end?(m[3]) } || false
    end

    # Whether a line declares an actor, in any form: the diagram is then a
    # use-case one (12 G10's `STILL_UNKNOWN`).
    def self.actor_line?(s : String) : Bool
      ACTOR_KW.matches?(undecorated(s)[0])
    end

    # A link end written as an actor's `:L:` or a use case's `(L)`.
    def self.usecase_end?(e : String) : Bool
      e.starts_with?(':') || (e.starts_with?('(') && !e.starts_with?("()"))
    end

    # What a business or decorated line that reads as no form is refused
    # as, or nil: read after the links, so `(A) --> (B) #red` is a link
    # with a color, not a decorated `(A)`. An `ENTITY` line (C4's
    # `actor "L" <<s>> as a`) is C4's.
    def self.usecase_refusal(text : String) : String?
      return "a business actor or use case written another way" if UC_BUSINESS.matches?(text)
      "an actor or a use case decorated another way" if UC_DECORATED.matches?(text) && !ENTITY.matches?(text)
    end

    # An actor's or a use case's declaring line (12 G10), read; false when
    # the line is none of its forms.
    private def usecase_declared?(text, raw, number) : Bool
      core, business, stereos, color = Parser.undecorated(text)
      d = {business, plain_stereos(stereos), color}
      case
      when m = ACTOR_KW.match(core)
        uc_keyword(m, "actor", raw, number, d)
      when m = COLON_ACTOR.match(core)
        declare(m[1], m[2]? || m[1], "actor", raw, number, d)
      when m = QUOTED_ACTOR.match(core)
        declare(m[1], m[2], "actor", raw, number, d)
      when m = USECASE_KW.match(core)
        uc_keyword(m, "usecase", raw, number, d)
      when m = PAREN_UC.match(core)
        declare(m[1], m[2]? || m[3]? || m[1], "usecase", raw, number, d)
      when m = QUOTED_UC.match(core)
        declare(m[1], m[2], "usecase", raw, number, d)
      when (m = BARE_NAME.match(core)) && !stereos.empty? && !business
        declare(m[1], m[1], "actor", raw, number, d)
      else
        return false
      end
      true
    end

    # An `actor` or a `usecase` line (12 G10): its name, or its `:L:`,
    # `(L)` or quoted label, then `as` and an alias; or its name, then `as`
    # and a quoted label. A quoted label after `as` follows only a name.
    private def uc_keyword(m, kind : String, raw, number, d) : Nil
      if label = m[5]?
        return gap(number, raw, "a #{kind} line with a label each side of as") unless m[1]?
        return declare(label, m[1], kind, raw, number, d)
      end
      label = m[2]? || m[3]? || m[1]
      declare(label, m[4]? || label, kind, raw, number, d)
    end

    # An actor or a use case declared (12 G10), named by `name`, with its
    # business mark, stereotypes and color (12 S53, S54). A name already of
    # that kind takes the new label (use-case-diagram-03); one of another
    # kind, or a link end nothing declared yet, is an error to the jar (u05,
    # u09).
    private def declare(label : String, name : String, kind : String, raw, number, d : {Bool, Array(String), String?}) : Nil
      business, stereos, color = d
      if i = @entities.index(&.alias.==(name))
        e = @entities[i]
        word = ->(k : String) { {"actor" => "an actor", "usecase" => "a use case", "interface" => "an interface"}[k]? || "a #{k}" }
        return gap(number, raw, "#{word.call(kind)} #{name} declared after a link names it") if e.unknown
        return gap(number, raw, "#{name} declared as #{word.call(kind)} after #{word.call(e.shape)}") unless e.shape == kind && e.plain?
        return gap(number, raw, "#{word.call(kind)} #{name} declared again with a business mark, stereotypes or a color") if business || !stereos.empty? || color
        @entities[i] = e.copy_with(label: label)
        return
      end
      before = @entities.size
      component(label, name, raw, number, shape: kind, stereos: stereos)
      @entities[-1] = @entities[-1].copy_with(business: business, color: color) if @entities.size > before
    end
  end
end
