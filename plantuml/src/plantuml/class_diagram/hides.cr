module PlantUML::ClassDiagram
  # What a class page hides, shows, removes and restores, and its direction (formal-spec
  # 14 G11, S31-S33; plan 2216 C8b): split from parser.cr, which is near the arch limit of
  # 500 non-comment lines.

  # A portion rule (`CucaDiagram.EntityHideOrShow`): the portion (`:field`, `:method`,
  # `:circle` or `:stereotype`), whether it shows, and the classes it reaches: by kind,
  # by stereotype (as `<<s>>`, compared whole), by one class's key, or all; with `empty`,
  # only those with no fields or no methods to display. `joined` is an `and` gender
  # (`empty`), which has no gender string: its stereotype rule reaches every label.
  record PortionRule, portion : Symbol, show : Bool, kind : String? = nil, stereo : String? = nil,
    name : String? = nil, empty : Symbol? = nil, joined : Bool = false, class_name : String? = nil do
    # `EntityGender.contains`.
    def contains?(e : Entity, fields : Int32, methods : Int32) : Bool
      return false if kind.try { |k| k != e.kind }
      return false if stereo.try { |s| e.stereotypes.none? { |l| "<<#{l}>>" == s } }
      return false if name.try { |n| n != e.name }
      return false if class_name.try { |n| n != e.short }
      return false if empty == :fields && fields > 0
      return false if empty == :methods && methods > 0
      true
    end

    # `CucaDiagram.isStereotypeLabelShown`: a rule with no gender string reaches every
    # label, one by stereotype only its own; one by kind or by class reaches none.
    def stereo_label?(label : String) : Bool
      return true if joined || (kind.nil? && stereo.nil? && name.nil? && class_name.nil?)
      stereo == "<<#{label}>>"
    end
  end

  # How one class is shown (14 S31): its fields, methods, spot and stereotype.
  record Portions, fields : Bool = true, methods : Bool = true, circle : Bool = true, stereotype : Bool = true,
    labels : Array(String)? = nil

  class Parser
    VIS_WORDS    = "public|private|protected|package"
    BY_VIS       = /\A(?<cmd>hide|show)#{ClassDiagram::WS}+(?<vis>(?:#{VIS_WORDS})(?:[,\s]+(?:#{VIS_WORDS}))*)#{ClassDiagram::WS}+(?<portion>members?|attributes?|fields?|methods?)\z/i
    BY_GENDER    = /\A(?<cmd>hide|show)#{ClassDiagram::WS}+(?:(?!empty#{ClassDiagram::WS})(?<gender>[\p{L}\p{N}_.]+|"[^"]+"|<<.*>>)#{ClassDiagram::WS}+)?(?:(?<empty>empty)#{ClassDiagram::WS}+)?(?<portion>members?|attributes?|fields?|methods?|circles?|circled?|stereotypes?)\z/i
    HIDE2        = /\A(?<cmd>hide|hide-class|show|show-class)#{ClassDiagram::WS}+(?<what>[^\s]+|<<.*>>)\z/i
    REMOVE       = /\A(?<cmd>remove|restore)#{ClassDiagram::WS}+(?<what>.+)\z/i
    RANKDIR      = /\A(?<dir>left#{ClassDiagram::WS}+to#{ClassDiagram::WS}+right|top#{ClassDiagram::WS}+to#{ClassDiagram::WS}+bottom)#{ClassDiagram::WS}+direction\z/i
    GENDER_KINDS = {"class", "object", "interface", "enum", "abstract", "annotation", "protocol", "struct",
                    "exception", "metaclass", "stereotype", "dataclass", "record"}
    VIS_MARKS = {"public" => '+', "private" => '-', "protected" => '#', "package" => '~'}

    # A hide, show, remove or restore line, or a direction, in the jar's order
    # (`CommonCommands.addCommonHides`, then `CommandHideShow2`, `CommandRemoveRestore`):
    # true when `text` was one (read or refused).
    private def hides(text : String, raw : String, number : Int32) : Bool
      if m = RANKDIR.match(text)
        @left_to_right = m["dir"].downcase.starts_with?("left")
      elsif m = BY_VIS.match(text)
        by_visibility(m)
      elsif m = BY_GENDER.match(text)
        by_gender(m, raw, number)
      elsif m = HIDE2.match(text)
        return !!gap(number, raw, "a hide or show inside a package") unless @group_stack.empty?
        @hides2 << ElementFilter::Rule.new(m["what"].strip, m["cmd"].downcase.starts_with?("show"))
      elsif m = REMOVE.match(text)
        return !!gap(number, raw, "a remove or restore inside a package") unless @group_stack.empty?
        @removed << ElementFilter::Rule.new(m["what"].strip, m["cmd"].downcase == "restore")
      else
        return false
      end
      true
    end

    # `CommandHideShowByVisibility`: each mark, for fields, methods or both.
    private def by_visibility(m) : Nil
      show = m["cmd"].downcase == "show"
      p = m["portion"].downcase[0, 3]
      m["vis"].downcase.split(/[,\s]+/).reject(&.empty?).each do |w|
        mark = VIS_MARKS[w]
        {false, true}.each do |method|
          next if method ? p.in?("att", "fie") : p == "met"
          show ? @vis_hidden.delete({mark, method}) : @vis_hidden << {mark, method}
        end
      end
    end

    # `CommandHideShowByGender.executeClassDiagram`.
    private def by_gender(m, raw, number) : Nil
      return gap(number, raw, "a hide or show inside a package") unless @group_stack.empty?
      show = m["cmd"].downcase == "show"
      portion = case m["portion"].downcase[0, 3]
                when "met"        then :method
                when "mem"        then :member
                when "att", "fie" then :field
                when "cir"        then :circle
                else                   :stereotype
                end
      rule = PortionRule.new(:field, show)
      if g = m["gender"]?
        if GENDER_KINDS.includes?(g.downcase)
          rule = rule.copy_with(kind: g.downcase)
        elsif g.starts_with?("<<")
          rule = rule.copy_with(stereo: g)
        else
          if portion == :method
            # `EntityGenderUtils.byClassName`: no class need exist yet.
            rule = rule.copy_with(class_name: unquote(g))
            # It makes the name (`quarkInContext`) before any class: a class declared
            # later by it takes its place among the classes (c8b-HideShow004).
            @reserved[unquote(g)] ||= @entities.size unless @entities.any?(&.short.==(unquote(g)))
          else
            e = @entities.find(&.short.==(unquote(g))) || return gap(number, raw, "a hide or show of #{g}, which is no class")
            rule = rule.copy_with(name: e.name)
          end
        end
      end
      if m["empty"]?
        rule = rule.copy_with(joined: true)
        if portion == :member
          @portion_rules << rule.copy_with(portion: :field, empty: :fields) << rule.copy_with(portion: :method, empty: :methods)
          return
        end
        rule = rule.copy_with(empty: portion == :field ? :fields : portion == :method ? :methods : nil)
      end
      if portion == :member
        @portion_rules << rule.copy_with(portion: :field) << rule.copy_with(portion: :method)
      else
        @portion_rules << rule.copy_with(portion: portion)
      end
    end

    # A class's stereotype labels (`Stereotype.getMultipleLabels`) and `$tags`.
    private def subject(e : Entity, unlinked : Bool) : ElementFilter::Subject
      ElementFilter::Subject.new(e.short, e.stereotypes, e.tags, unlinked)
    end

    # The removals and hides, read at the end in source order (`CucaDiagram.isRemoved`,
    # `isHidden`, 14 S32): a removed class and its links leave the page, a hidden one is
    # laid out and not drawn. A note with one link follows its class.
    private def filter_elements : Set(String)
      return Set(String).new if @removed.empty? && @hides2.empty?
      plain = @removed.reject { |r| ElementFilter.unlinked?(r) }
      gone_plain = @entities.select { |e| ElementFilter.filtered?(plain, subject(e, false)) }.map(&.name).to_set
      unlinked = ->(e : Entity) do
        @links.none? { |l| !l.invisible && {l.from, l.to}.includes?(e.name) && !gone_plain.includes?(l.from == e.name ? l.to : l.from) }
      end
      owner = ->(e : Entity) { note_owner(e) || e }
      removed = @entities.select { |e| ElementFilter.filtered?(@removed, subject(owner.call(e), unlinked.call(owner.call(e)))) }.map(&.name).to_set
      hidden = @entities.select { |e| ElementFilter.filtered?(@hides2, subject(owner.call(e), unlinked.call(owner.call(e)))) }.map(&.name).to_set
      if @groups.any? { |grp| @entities.select(&.group.==(grp.key)).all? { |e| removed.includes?(e.name) } && @entities.any?(&.group.==(grp.key)) }
        gap(1, "", "a package all of whose classes are removed")
      end
      @entities.reject! { |e| removed.includes?(e.name) }
      @links.reject! { |l| removed.includes?(l.from) || removed.includes?(l.to) }
      hidden - removed
    end

    # A note's class, when the note has exactly one visible link and its other end is no
    # note (`isNoteWithSingleLinkAttachedTo`).
    private def note_owner(e : Entity) : Entity?
      return nil unless e.kind == "note"
      mine = @links.reject(&.invisible).select { |l| {l.from, l.to}.includes?(e.name) }
      return nil unless mine.size == 1
      other = mine[0].from == e.name ? mine[0].to : mine[0].from
      @entities.find(&.name.==(other)).try { |o| o.kind == "note" ? nil : o }
    end
  end

  class Graph
    # 14 S31-S33: the portion rules, the visibilities hidden (mark, method?), the
    # classes hidden, and `left to right direction`.
    property portion_rules = [] of PortionRule
    property vis_hidden = Set({Char, Bool}).new
    property hidden = Set(String).new
    property? left_to_right = false
    # How many classes were written before any `remove`: a page `remove` leaves with one
    # is still laid out by dot (12 S34, as the description path measured it).
    property written = 0

    # A class's portions as the rules leave them (`showPortion`), and its members to
    # display after the hidden visibilities.
    def portions(e : Entity) : Portions
      fields = e.fields.count { |f| shown?(f) }
      methods = e.methods.count { |f| shown?(f) }
      show = ->(p : Symbol) do
        portion_rules.reduce(true) { |acc, r| r.portion == p && r.contains?(e, fields, methods) ? r.show : acc }
      end
      # Each stereotype label is shown or hidden on its own (`isStereotypeLabelShown`;
      # c8d-hs001 hides `«focus»` and keeps `«Entity»`).
      labels = e.stereotypes.select { |s| portion_rules.reduce(true) { |acc, r| r.portion == :stereotype && r.stereo_label?(s) ? r.show : acc } }
      Portions.new(show.call(:field), show.call(:method), show.call(:circle), e.stereotype.nil? || !labels.empty?, labels)
    end

    # A member's visibility not hidden (`hideVisibilityModifier`).
    def shown?(f : Member) : Bool
      v = f.visibility || return true
      !vis_hidden.includes?({v, f.method?})
    end
  end
end

module PlantUML::ClassDiagram
  # A participant-less page with a `hide`, `show`, `remove` or `restore` line, or a
  # direction, is a class page to the jar (14 G1, C8b). These lines are not class
  # lines: a sequence diagram with one stays one (quirk 4).
  def self.hide_lines?(text : String) : Bool
    PlantUML.source_lines(text).any? do |l|
      s = l.strip
      Parser::RANKDIR.matches?(s) || Parser::BY_VIS.matches?(s) || Parser::BY_GENDER.matches?(s) ||
        Parser::HIDE2.matches?(s) || Parser::REMOVE.matches?(s)
    end
  end
end

module PlantUML::ClassDiagram
  class Parser
    # The classes in the order their names were made: a class named by `show B methods`
    # before its declaration takes the place that line gave it (`Plasma` keeps quarks in
    # the order they were made).
    private def reserve_order : Nil
      return if @reserved.empty?
      keyed = @entities.map_with_index { |e, i| {@reserved[e.short]?.try { |r| r - 0.5 } || i.to_f, e} }
      @entities.replace(keyed.sort_by! { |(k, _)| k }.map(&.[1]))
    end
  end
end
