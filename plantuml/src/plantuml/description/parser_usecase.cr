module PlantUML::Description
  # Actors and use cases in a plain diagram (12 G10, S51, S52): the lines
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
    # The forms U1b draws, refused by name until then: a business actor or
    # use case (`actor/`, `:L:/`, `usecase/`, `(L)/`), and a stereotype or a
    # color on an actor or a use case.
    UC_BUSINESS  = /\A(?:(?:actor|usecase)\/|(?::[^:]+:|\([^()]+\))\/)/i
    UC_DECORATED = /\A(?:(?:actor|usecase)#{WS}+[^<#]*|:[^:]+:[^<#]*|\([^()]+\)[^<#]*)(?:<<|#[\p{L}\p{N}])/i

    # Whether a line is an actor's or a use case's (12 G10): the hand-off
    # takes a source whose first catch-all is one, and a link from or to a
    # `:L:` or a `(L)`. `actor X` alone is a sequence participant, and no
    # catch-all.
    #
    # A business form or a decorated one (U1b's) hands over too, to be
    # refused by name, but not when it begins `actor`: `actor B #red` is
    # a sequence participant with a color.
    def self.usecase_line?(s : String) : Bool
      return true if COLON_ACTOR.matches?(s) || QUOTED_ACTOR.matches?(s) || USECASE_KW.matches?(s) ||
                     PAREN_UC.matches?(s) || QUOTED_UC.matches?(s)
      return true if (UC_BUSINESS.matches?(s) || UC_DECORATED.matches?(s)) && !s.downcase.starts_with?("actor")
      PLAIN_LINK.match(s).try { |m| usecase_end?(m[1]) || usecase_end?(m[3]) } || false
    end

    # A link end written as an actor's `:L:` or a use case's `(L)`.
    def self.usecase_end?(e : String) : Bool
      e.starts_with?(':') || (e.starts_with?('(') && !e.starts_with?("()"))
    end

    # What a line of U1b's forms is refused as, or nil: read after the
    # links, so `(A) --> (B) #red` is a link with a color, not a decorated
    # `(A)`.
    # An `ENTITY` line (C4's `actor "L" <<s>> as a`) is C4's.
    def self.usecase_refusal(text : String) : String?
      return "a business actor or use case" if UC_BUSINESS.matches?(text)
      "an actor or a use case with a stereotype or a color" if UC_DECORATED.matches?(text) && !ENTITY.matches?(text)
    end

    # An actor's or a use case's declaring line (12 G10), read; false when
    # the line is none of its forms.
    private def usecase_declared?(text, raw, number) : Bool
      case
      when m = ACTOR_KW.match(text)
        uc_keyword(m, "actor", raw, number)
      when m = COLON_ACTOR.match(text)
        declare(m[1], m[2]? || m[1], "actor", raw, number)
      when m = QUOTED_ACTOR.match(text)
        declare(m[1], m[2], "actor", raw, number)
      when m = USECASE_KW.match(text)
        uc_keyword(m, "usecase", raw, number)
      when m = PAREN_UC.match(text)
        declare(m[1], m[2]? || m[3]? || m[1], "usecase", raw, number)
      when m = QUOTED_UC.match(text)
        declare(m[1], m[2], "usecase", raw, number)
      else
        return false
      end
      true
    end

    # An `actor` or a `usecase` line (12 G10): its name, or its `:L:`,
    # `(L)` or quoted label, then `as` and an alias; or its name, then `as`
    # and a quoted label. A quoted label after `as` follows only a name.
    private def uc_keyword(m, kind : String, raw, number) : Nil
      if label = m[5]?
        return gap(number, raw, "a #{kind} line with a label each side of as") unless m[1]?
        return declare(label, m[1], kind, raw, number)
      end
      label = m[2]? || m[3]? || m[1]
      declare(label, m[4]? || label, kind, raw, number)
    end

    # An actor or a use case declared (12 G10), named by `name`. A name
    # already of that kind takes the new label (use-case-diagram-03); one of
    # another kind, or a link end nothing declared yet, is an error to the
    # jar (u05, u09).
    private def declare(label : String, name : String, kind : String, raw, number) : Nil
      if i = @entities.index(&.alias.==(name))
        e = @entities[i]
        word = ->(k : String) { {"actor" => "an actor", "usecase" => "a use case", "interface" => "an interface"}[k]? || "a #{k}" }
        return gap(number, raw, "#{word.call(kind)} #{name} declared after a link names it") if e.unknown
        return gap(number, raw, "#{name} declared as #{word.call(kind)} after #{word.call(e.shape)}") unless e.shape == kind && e.plain?
        @entities[i] = e.copy_with(label: label)
        return
      end
      component(label, name, raw, number, shape: kind)
    end
  end
end
