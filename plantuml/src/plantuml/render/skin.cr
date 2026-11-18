require "./colour"
require "./skin_c4"
require "./arrow_tag"

module PlantUML::Render
  # What 07's cosmetic skinparams paint, resolved for one diagram: a
  # colour, a stroke width, a dash or a corner for each *role* the
  # emitter draws (plan 318 slice 8). It knows nothing of SVG; the
  # emitter asks it, and so does the instrument that reads the emitter's
  # output back (`OracleGeometry`), which keys on these same paints.
  #
  # **A role is an element and a property** (`{"arrow", LINE}`), as
  # PlantUML's style tree has them. `KEYS` says which roles each
  # normalised skinparam key sets, after `FromSkinparamToStyle`'s table
  # (1.2026.3) and checked key by key against the teoz oracle on
  # 2026-10-11: each key was set alone on a diagram drawing every
  # element, and the SVG compared with the plain one. `ROOT` keys
  # (`defaultFontColor`, `RoundCorner`) reach the property on every
  # element.
  #
  # **The last one written wins**, wherever in the tree it sits, and a
  # `<<stereotype>>`-qualified key beats every unqualified one. Measured
  # 2026-10-11, in both orders: `defaultFontColor` and
  # `participantFontColor`; `RoundCorner` and `participantRoundCorner`;
  # `noteBackgroundColor` and `hnoteBackgroundColor`;
  # `sequenceLifeLineBorderColor` and `sequenceDelayBorderColor` on a
  # delay; `participantBackgroundColor` and
  # `participantBackgroundColor<<X>>` (the qualified one wins either way,
  # and `<<x>>` matches `<<X>>`). In one order: `defaultFontColor` after
  # `arrowFontColor`, `RoundCorner` after `legendBorderRoundCorner`.
  class Skin
    FILL      = :fill
    LINE      = :line
    THICKNESS = :thickness
    FONT      = :font
    ROUND     = :round
    STYLE     = :style
    # A stereotype line's colour: its own keys, and every key that colours
    # the name too (`stereotype_writes`).
    STEREO_FONT = :stereofont

    alias Role = {String, Symbol}

    # The participant kinds, each its own element (`addMagic`).
    KINDS = %w(participant actor boundary control collections database entity queue)

    # The note shapes. A `note…` key reaches all three, an `hnote…` or
    # `rnote…` key only its own (`noteBackgroundColor` filled the note's
    # path and fold, the hnote's polygon and the rnote's rect).
    NOTES = %w(note hnote rnote)

    KEYS = {} of String => Array(Role)

    # The defaults: what the emitter draws with no skinparam (T1 and the
    # 2026-10-11 corpus). A role with no default here is not drawn unless
    # set (a group's body, a ref's body, the document's background rect).
    DEFAULTS = {} of Role => String

    private def self.key(name : String, *roles : Role) : Nil
      (KEYS[name] ||= [] of Role).concat(roles.to_a)
    end

    KINDS.each do |k|
      key("#{k}backgroundcolor", {k, FILL})
      key("#{k}bordercolor", {k, LINE})
      key("#{k}borderthickness", {k, THICKNESS})
      key("#{k}fontcolor", {k, FONT})
      key("#{k}roundcorner", {k, ROUND})
      key("#{k}borderstyle", {k, STYLE})
      key("#{k}stereotypefontcolor", {k, STEREO_FONT})
      DEFAULTS[{k, FILL}] = "#E2E2F0"
      DEFAULTS[{k, LINE}] = "#181818"
      DEFAULTS[{k, THICKNESS}] = "0.5"
    end
    DEFAULTS[{"participant", ROUND}] = "5"
    # Measured 2026-10-11 on 1.2026.3 and 1.2026.8 (plan 318,
    # lane-puml-stereo): `sequenceStereotypeFontColor` colours a
    # participant's and an actor's stereotype line, and is taken to reach
    # every kind as the kind keys do (the other six unmeasured); with
    # `participantStereotypeFontColor` the last written wins.
    KINDS.each { |k| key("sequencestereotypefontcolor", {k, STEREO_FONT}) }

    {"backgroundcolor" => FILL, "bordercolor" => LINE, "borderthickness" => THICKNESS, "fontcolor" => FONT}.each do |suffix, prop|
      NOTES.each { |n| key("note#{suffix}", {n, prop}) }
    end
    %w(hnote rnote).each do |n|
      key("#{n}backgroundcolor", {n, FILL})
      key("#{n}bordercolor", {n, LINE})
      key("#{n}borderthickness", {n, THICKNESS})
      key("#{n}fontcolor", {n, FONT})
      key("#{n}borderstyle", {n, STYLE})
      key("#{n}roundcorner", {n, ROUND})
    end
    NOTES.each do |n|
      DEFAULTS[{n, FILL}] = "#FEFFDD"
      DEFAULTS[{n, LINE}] = "#181818"
      DEFAULTS[{n, THICKNESS}] = "0.5"
    end

    # The lifeline's colour also strokes the delay's dotted lifeline and
    # the destroy cross (`sequenceLifeLineBorderColor`: the dashed and
    # dotted lines and both cross strokes, measured).
    key("sequencelifelinebordercolor", {"lifeline", LINE}, {"delay", LINE}, {"cross", LINE})
    key("sequencelifelinebackgroundcolor", {"activation", FILL})
    key("sequencedelaybordercolor", {"delay", LINE})
    key("sequencedelayfontcolor", {"delay", FONT})
    DEFAULTS[{"lifeline", LINE}] = "#181818"
    DEFAULTS[{"delay", LINE}] = "#181818"
    DEFAULTS[{"cross", LINE}] = "#A80036"
    DEFAULTS[{"activation", FILL}] = "#FFFFFF"
    DEFAULTS[{"activation", LINE}] = "#181818"

    key("arrowcolor", {"arrow", LINE})
    key("arrowthickness", {"arrow", THICKNESS})
    key("arrowstyle", {"arrow", STYLE})
    key("arrowfontcolor", {"arrow", FONT})
    DEFAULTS[{"arrow", LINE}] = "#181818"
    DEFAULTS[{"arrow", THICKNESS}] = "1"

    # A group: the border strokes the frame, the tab and the else line;
    # its thickness reaches the frame only (the tab stays 1.5); the
    # header's font is the tab's name, the group's own font its `[label]`.
    key("sequencegroupbordercolor", {"group", LINE})
    key("sequencegroupborderthickness", {"group", THICKNESS})
    key("sequencegroupbackgroundcolor", {"groupheader", FILL})
    key("sequencegroupbodybackgroundcolor", {"groupbody", FILL})
    key("sequencegroupfontcolor", {"group", FONT})
    key("sequencegroupheaderfontcolor", {"groupheader", FONT})
    DEFAULTS[{"group", LINE}] = "#000000"
    DEFAULTS[{"group", THICKNESS}] = "1.5"
    DEFAULTS[{"groupheader", FILL}] = "#EEEEEE"

    key("sequencedividerbackgroundcolor", {"divider", FILL})
    key("sequencedividerbordercolor", {"divider", LINE})
    key("sequencedividerborderthickness", {"divider", THICKNESS})
    key("sequencedividerfontcolor", {"divider", FONT})
    DEFAULTS[{"divider", FILL}] = "#EEEEEE"
    DEFAULTS[{"divider", LINE}] = "#000000"
    DEFAULTS[{"divider", THICKNESS}] = "2"

    key("sequencereferencebordercolor", {"reference", LINE})
    key("sequencereferencebackgroundcolor", {"reference", FILL})
    key("sequencereferenceheaderbackgroundcolor", {"referenceheader", FILL})
    key("sequencereferencefontcolor", {"reference", FONT})
    DEFAULTS[{"reference", LINE}] = "#000000"
    DEFAULTS[{"reference", FILL}] = Colour::NONE
    DEFAULTS[{"referenceheader", FILL}] = "#EEEEEE"

    key("sequenceboxbordercolor", {"box", LINE})
    key("sequenceboxbackgroundcolor", {"box", FILL})
    key("sequenceboxfontcolor", {"box", FONT})
    DEFAULTS[{"box", FILL}] = "#DDDDDD"
    DEFAULTS[{"box", LINE}] = "#181818"

    key("legendbordercolor", {"legend", LINE})
    key("legendbackgroundcolor", {"legend", FILL})
    key("legendfontcolor", {"legend", FONT})
    key("legendborderthickness", {"legend", THICKNESS})
    key("legendborderroundcorner", {"legend", ROUND})
    DEFAULTS[{"legend", FILL}] = "#DDDDDD"
    DEFAULTS[{"legend", LINE}] = "#000000"
    DEFAULTS[{"legend", THICKNESS}] = "1"
    DEFAULTS[{"legend", ROUND}] = "15"

    # The chrome's text (`document.<element>` in 1.2026.8's style tree,
    # `FromSkinparamToStyle.addConFont`). The chrome is drawn from the
    # finished diagram, so these keys and `defaultFontColor` reach it
    # wherever they are written, the last of them winning (07 T141).
    CHROME = %w(title caption header footer)
    CHROME.each { |e| key("#{e}fontcolor", {e, FONT}) }
    DEFAULTS[{"title", FONT}] = "#000000"
    DEFAULTS[{"caption", FONT}] = "#000000"
    DEFAULTS[{"header", FONT}] = "#888888"
    DEFAULTS[{"footer", FONT}] = "#888888"

    key("backgroundcolor", {"document", FILL})

    # Keys that reach one property on every element.
    ROOT = {"defaultfontcolor" => FONT, "roundcorner" => ROUND}

    DEFAULT_FONT = "#000000"

    # The keys the emitter draws, normalised (`Skinparam.normalize`): the
    # 106 "cosmetic, drawn" keys of 07's *Under teoz: the cosmetic rows, key
    # by key* (`sequenceArrowColor` and `arrowColor` are one key here).
    # `KEYS` says what a key reaches; this says which the shard honours.
    # The rest of `KEYS` is refused by name as any undrawn key is: one
    # that moves something (`actorBorderThickness`). `hyperlinkColor`
    # colours a link, which `Skin#hyperlink` reads. One that changes nothing
    # is in `IGNORED`.
    DRAWN = Set(String).new

    KINDS.each do |k|
      %w(backgroundcolor bordercolor fontcolor borderstyle).each { |p| DRAWN << "#{k}#{p}" }
      DRAWN << "#{k}borderthickness" unless k == "actor"
    end
    DRAWN.concat(%w(participantroundcorner collectionsroundcorner hnoteborderstyle rnoteborderstyle rnoteroundcorner))
    # A stereotype line's colour, drawn since stereotyped heads are
    # (plan 318, lane-puml-stereo).
    KINDS.each { |k| DRAWN << "#{k}stereotypefontcolor" }
    DRAWN << "sequencestereotypefontcolor"
    NOTES.each { |n| %w(backgroundcolor bordercolor fontcolor borderthickness).each { |p| DRAWN << "#{n}#{p}" } }
    DRAWN.concat(%w(arrowcolor arrowfontcolor arrowthickness arrowstyle
      sequencelifelinebordercolor sequencelifelinebackgroundcolor sequencedelaybordercolor sequencedelayfontcolor
      sequencegroupbordercolor sequencegroupbackgroundcolor sequencegroupbodybackgroundcolor
      sequencegroupborderthickness sequencegroupfontcolor sequencegroupheaderfontcolor
      sequencedividerbackgroundcolor sequencedividerbordercolor sequencedividerborderthickness sequencedividerfontcolor
      sequencereferencebordercolor sequencereferencebackgroundcolor sequencereferenceheaderbackgroundcolor
      sequencereferencefontcolor sequenceboxbordercolor sequenceboxbackgroundcolor sequenceboxfontcolor
      legendbordercolor legendbackgroundcolor legendfontcolor legendborderthickness legendborderroundcorner
      backgroundcolor defaultfontcolor roundcorner monochrome participant
      titlefontcolor captionfontcolor headerfontcolor footerfontcolor))

    # Whether the shard draws `key` (as written). A `<<stereotype>>`
    # qualifies a participant kind's own keys, as `addMagic` makes them,
    # and a box's (`sequencebox<<st>>`, RND-3a, plan 318 note 549); on any
    # other key it is not drawn.
    def self.drawn?(key : String) : Bool
      k = Skinparam.normalize(key)
      if m = /\A(.*)<<.*>>\z/.match(k)
        k = m[1]
        # A message's tag (`ArrowTag`): drawn on the messages it names,
        # and never as the unqualified `ArrowColor` (`raw` skips it).
        return true if k == ArrowTag::KEY
        return false unless KINDS.any? { |kind| k.starts_with?(kind) } || k.starts_with?("sequencebox")
      end
      DRAWN.includes?(k)
    end

    # Keys the oracle draws nothing for, accepted and ignored under "Match
    # PlantUML" rather than refused. Each was set alone on a diagram
    # drawing an actor, a stereotyped participant, a queue, collections,
    # an activation, a delay, a self-message and a note of each shape, and
    # the SVG, its source instruction cut, was byte for byte the plain
    # one's on 1.2026.3 and on 1.2026.8 (burl-ff on 1.2026.8, then
    # 2026-10-11, plan 318 lane-puml-stereo; `participantRoundCorner 20`
    # and `noteBorderColor red`, the controls, both moved). Unqualified
    # only: a `<<stereotype>>` form of one is unmeasured.
    #
    # The second row is the rest of 07's "no change" keys, measured the
    # same way on 2026-10-11 (plan 318, lane-puml-geom6) on a diagram
    # drawing every glyph kind, a note of each shape, a stereotyped rnote,
    # a link and a `newpage`: byte for byte the plain SVG, both pages, on
    # both versions (`hyperlinkColor red` and `noteShadowing true`, the
    # controls, both moved). Neither version draws a note's stereotype in
    # any form, so `rnoteStereotypeFontColor` has nothing to colour; and
    # 1.2026.8's page separator keeps `#181818` under
    # `sequenceNewpageSeparatorColor`.
    IGNORED = %w(actorroundcorner noteborderstyle noteroundcorner hnotestereotypefontcolor
      arrowheadcolor sequencelifelineborderthickness queuediagonalcorner) +
              %w(boundaryroundcorner controlroundcorner databaseroundcorner entityroundcorner queueroundcorner
                hnoteroundcorner actordiagonalcorner boundarydiagonalcorner controldiagonalcorner
                databasediagonalcorner entitydiagonalcorner hnotediagonalcorner rnotediagonalcorner
                notediagonalcorner rnotestereotypefontcolor sequencenewpageseparatorcolor)

    # A box's keys that draw nothing in 1.2026.8, under a stereotype as
    # well as without one: each set alone at a contrasting value, on a box
    # with one stereotype and with two, the SVG byte for byte the plain
    # one's (plan 318 note 549, `s15` `s21` `s22` `s27` `s28` `u1`-`u3`;
    # `BorderStyle` dashed, dotted and bold also in note 512, RND-1). A
    # box's stereotype is never drawn, so its stereotype keys have nothing
    # to reach. The unqualified `sequenceBoxStereotypeFont…` and
    # `sequenceBoxFontStyle` are not measured and stay refused.
    BOX_IGNORED        = %w(borderstyle borderthickness roundcorner fontsize)
    BOX_STEREO_IGNORED = BOX_IGNORED + %w(stereotypefontcolor stereotypefontsize fontstyle)

    # The four keys C4's `AddElementTag` writes under a rectangle or a
    # person, for a tag of any name. 1.2026.8 has no rectangle or person in
    # a sequence diagram, so they draw nothing: each set alone at a
    # contrasting value under `<<v1>>`, early or late, and as C4's block,
    # over a head of each kind tagged `<<v1>>`, a note and a `<<v1>>` box,
    # the SVG byte for byte the plain one's, where
    # `participant<<v1>>BackgroundColor` and `actor<<v1>>BackgroundColor`
    # moved (07 T145). `C4_IGNORED`'s other rows are measured for C4's own
    # stereotypes only.
    C4_TAG_IGNORED = %w(backgroundcolor fontcolor stereotypefontcolor bordercolor)

    def self.ignored?(key : String) : Bool
      k = Skinparam.normalize(key)
      if m = /\Asequencebox(.*)<<.*>>\z/.match(k)
        return BOX_STEREO_IGNORED.includes?(m[1])
      end
      if (m = /\A(?:rectangle|person)(.*)<<.*>>\z/.match(k)) && C4_TAG_IGNORED.includes?(m[1])
        return true
      end
      return true if (m = /\Asequencebox(.*)\z/.match(k)) && BOX_IGNORED.includes?(m[1])
      IGNORED.includes?(k) || C4_IGNORED.includes?(k) || k == PACKAGE_FILL
    end

    # Every drawn key's value read as its role reads it, so a value no role
    # can draw is refused before anything is laid out, naming key and
    # value; and the one context refusal: `RoundCorner` bends a note's
    # outline and fold and a group's or ref's tab into arcs (measured
    # 2026-10-11), which the shard does not draw, so it is refused with
    # any of those, naming the element. `packageBackgroundColor` is
    # ignored only as `transparent` (`PACKAGE_FILL`), and any other value
    # is refused here, on its own line.
    def self.check(d : Diagram) : Nil
      skin = Skin.for(d)
      skin.monochrome
      d.elements.each do |el|
        next unless el.is_a?(Skinparam) && el.normalized_key == PACKAGE_FILL
        next if package_fill_transparent?(el.value)
        raise Refused.new("packageBackgroundColor other than transparent (1.2026.8 fills group frames with it)", el.line_number)
      end
      d.elements.each do |el|
        next unless el.is_a?(Skinparam) && drawn?(el.key)
        next ArrowTag.parse(el.value, el.key, el.line_number) if el.normalized_key.starts_with?("#{ArrowTag::KEY}<<")
        k = el.normalized_key.sub(/<<.*>>\z/, "")
        case k
        when "monochrome"  then nil
        when "participant" then skin.underline?
        when /color\z/     then Colour.parse(el.value, "skinparam #{el.key}", el.line_number)
        when /style\z/     then skin.dash_of(el)
        else
          n = el.value.strip.to_f?
          raise Refused.new("skinparam #{el.key} #{el.value.strip}", el.line_number) unless n && n >= 0
        end
      end
      return unless d.elements.any? { |el| el.is_a?(Skinparam) && el.normalized_key == "roundcorner" }
      d.elements.each do |el|
        what = case el
               when Note       then "a note" if el.shape.folded?
               when GroupStart then "a group"
               when Ref        then "a ref"
               end
        raise Refused.new("skinparam RoundCorner with #{what}", el.line_number) if what
      end
    end

    getter diagram : Diagram
    # What the diagram's `<style>` draws (plan 1354 S12c), read once.
    getter seq_style : SeqStyle { SeqStyle.of(@diagram) }

    def initialize(@diagram)
    end

    def self.for(d : Diagram) : Skin
      new(d)
    end

    # Every skinparam element of the diagram that sets one of `roles`, in
    # source order, with the stereotype it is qualified by. With `before`,
    # only those ahead of the element at that index.
    private def writes(*roles : Role, before : Int32? = nil) : Array({Skinparam, String?})
      found = [] of {Skinparam, String?}
      @diagram.elements.each_with_index do |el, i|
        break if before && i >= before
        next unless el.is_a?(Skinparam)
        k, stereo = Skin.split_key(el.normalized_key)
        hit = roles.any? { |role| KEYS[k]?.try(&.includes?(role)) || ROOT[k]? == role[1] }
        found << {el, stereo} if hit
      end
      found
    end

    # The raw value written for `role`: the qualified key `Skin.applying`
    # picks for `stereotype`'s labels, else the last unqualified one, else
    # nil. A qualified key beats an unqualified one written after it
    # (probe q06, plan 1354 M8, 2026-11-17). A stereotype line's colour
    # (`STEREO_FONT`) is the last of its own keys and the name's
    # (`defaultFontColor` or `participantFontColor` written after
    # `participantStereotypeFontColor` wins, measured 2026-10-11).
    def raw(element : String, prop : Symbol, stereotype : String? = nil, before : Int32? = nil) : Skinparam?
      w = prop == STEREO_FONT ? writes({element, FONT}, {element, STEREO_FONT}, before: before) : writes({element, prop}, before: before)
      if stereotype
        qualified = w.compact_map { |el, st| st ? {el, st} : nil }
        Skin.applying(qualified, Skin.labels(stereotype)).try { |el| return el }
      end
      w.reverse_each { |el, st| return el unless st }
      nil
    end

    # Of `written`, each a key with its stereotype qualifier and in the
    # order written, the key 1.2026.10 applies to an element whose labels
    # are `labels` (as `Skin.labels` spells them), or nil.
    #
    # A qualifier applies when the element carries every stereotype it
    # names: `a&b` names `a` and `b`, and applies to `<<a>><<b>>` but not to
    # `<<a>>`. An element's own `<<a&b>>` is one label that no qualifier
    # names, so nothing applies to it. Of the keys that apply, the one
    # naming the most stereotypes wins, then the one written last. So the
    # order of the element's labels does not matter: with
    # `participantBackgroundColor<<A>>` then `<<B>>`, both `<<A>> <<B>>` and
    # `<<B>> <<A>>` fill as `<<B>>`, and `<<a&b>>` written first still beats
    # `<<a>>` written after it (probes q03, f1 to f4, on 1.2026.10, plan
    # 1354 M8, 2026-11-17). The jar ranks a style by its stereotype count,
    # then by where it was parsed (`Specificity.compareTo` at a00eddaf).
    # 1.2026.8 took the first label that had a key, and applied no `&` key.
    def self.applying(written : Array({T, String}), labels : Array(String)) : T? forall T
      best = nil
      best_count = 0
      written.each do |el, qualifier|
        parts = qualifier_parts(qualifier)
        # A qualifier naming no stereotype never gets here from `writes`
        # (`Skin.split_key`).
        next if parts.empty?
        next unless parts.all? { |p| labels.includes?(p) }
        next if parts.size < best_count
        best, best_count = el, parts.size
      end
      best
    end

    # The stereotypes a key's qualifier names, split on `&` as Java's
    # `String.split` does (`FromSkinparamToStyle.addStyle` at a00eddaf):
    # `a&b` is `a` and `b`, and trailing empty parts are dropped, so `a&`
    # is `a`. Parts are neither trimmed nor de-duplicated: `a & b` names
    # `a ` and ` b` and applies to nothing, and `a&a` names two, which
    # outranks `a`. A leading empty part (`&a`) applies to nothing (probes
    # k1 to k5, 1.2026.10, plan 1354 M8, 2026-11-17).
    # A normalised key's name and its stereotype qualifier. A qualifier
    # whose parts are empty, `<<&>>` or `<<&&>>`, gives the style no
    # stereotype at all, so it is the unqualified key: it fills every
    # participant and colours every arrow, stereotyped or not, and written
    # after a participant it is refused as the plain key is (probes amp,
    # amp2, amp-before, amp-arrow, amp-arrow-st on 1.2026.10, plan 1354,
    # 2026-11-17). Before, the shard drew such a key as absent.
    def self.split_key(key : String) : {String, String?}
      return {key, nil} unless m = /\A(.*)<<(.*)>>\z/.match(key)
      stereo = m[2].strip
      {m[1], qualifier_parts(stereo).empty? ? nil : stereo}
    end

    def self.qualifier_parts(qualifier : String) : Array(String)
      parts = qualifier.split('&')
      while parts.last? == ""
        parts.pop
      end
      parts
    end

    # A stereotype's labels as a qualified key names them, in order:
    # `<<A>> <<B>>` (kept by the parser as `A>> <<B`) is `a` and `b`. A
    # label loses its `_` and `.` as the key's does (`Skinparam.normalize`):
    # 1.2026.8 matches `participantBackgroundColor<<my_st>>`, and
    # `<<myst>>` too, to `participant A <<my_st>>` (burl-44, 2026-10-16;
    # until RND-3a the shard drew that participant unfilled, a wrong
    # picture). C4's `<<container_boundary>>` is one such label.
    def self.labels(stereotype : String) : Array(String)
      "<<#{stereotype}>>".scan(/<<(.*?)>>/).map(&.[1].strip.downcase.gsub(/[_.]/, ""))
    end

    # A colour role, through `monochrome`: the hex (or `none`) to draw.
    # With `before`, the colour as written ahead of the element at that
    # index, for a key 1.2026.8 applies from its line onward.
    def colour(element : String, prop : Symbol, stereotype : String? = nil, before : Int32? = nil) : String?
      v = if el = raw(element, prop, stereotype, before)
            Colour.parse(el.value, "skinparam #{el.key}", el.line_number)
          elsif element == "arrow" && prop == LINE && (styled = seq_style.arrow_colour)
            # A `<style>` arrow LineColor (plan 1354 S12c); `SeqStyle` refuses it
            # beside any ArrowColor key, so no skinparam is set here.
            styled
          elsif default = DEFAULTS[{element, prop}]?
            default
          elsif prop == FONT || prop == STEREO_FONT
            DEFAULT_FONT
          end
      v && mono(v)
    end

    def colour!(element : String, prop : Symbol, stereotype : String? = nil, before : Int32? = nil) : String
      colour(element, prop, stereotype, before) || raise "no default #{element} #{prop}"
    end

    # A number role (a stroke width, a corner): the value written, or the
    # default. A width of `4` prints as `4`, `0.5` as `0.5`.
    def number(element : String, prop : Symbol, stereotype : String? = nil) : Float64?
      if el = raw(element, prop, stereotype)
        n = el.value.strip.to_f?
        raise Refused.new("skinparam #{el.key} #{el.value.strip}", el.line_number) unless n && n >= 0
        n
      else
        DEFAULTS[{element, prop}]?.try(&.to_f)
      end
    end

    # A border style as a dash: `dashed` is 7,7 and `dotted` 1,1 (measured;
    # Java maps `dotted` to "1;3" and draws 1,1). nil is solid.
    def dash(element : String, stereotype : String? = nil) : {Float64, Float64}?
      el = raw(element, STYLE, stereotype) || return nil
      dash_of(el)
    end

    def dash_of(el : Skinparam) : {Float64, Float64}
      case el.value.strip.downcase
      when "dashed" then {7.0, 7.0}
      when "dotted" then {1.0, 1.0}
      else               raise Refused.new("skinparam #{el.key} #{el.value.strip}", el.line_number)
      end
    end

    # `skinparam monochrome true` or `reverse`, else nil.
    def monochrome : Symbol?
      v = nil
      @diagram.elements.each { |el| v = el.value.strip.downcase if el.is_a?(Skinparam) && el.normalized_key == "monochrome" }
      case v
      when nil, "false" then nil
      when "true"       then :grey
      when "reverse"    then :reverse
      else                   raise Refused.new("skinparam monochrome #{v}")
      end
    end

    def mono(hex : String) : String
      case monochrome
      when :grey    then Colour.mono(hex, false)
      when :reverse then Colour.mono(hex, true)
      else               hex
      end
    end

    # `skinparam sequenceParticipant underline` (normalised `participant`):
    # every head and footbox name underlined, nothing moved (T76).
    def underline? : Bool
      v = nil
      @diagram.elements.each { |el| v = el.value.strip.downcase if el.is_a?(Skinparam) && el.normalized_key == "participant" }
      return false if v.nil?
      v == "underline" || raise Refused.new("skinparam sequenceParticipant #{v}")
    end

    # A link's colour: `skinparam hyperlinkColor`, the last written, else
    # blue (`SkinParam.getHyperlinkColor`, skin/SkinParam.java:305-310;
    # `red` draws #F00 and `#123456` itself, 1.2026.8, 2026-11-08). One
    # that draws nothing, and any under `monochrome`, are unmeasured.
    def hyperlink : String
      raise Refused.new("a link under skinparam monochrome") if monochrome
      key = nil
      @diagram.elements.each { |el| key = el if el.is_a?(Skinparam) && el.normalized_key == "hyperlinkcolor" }
      return "#0000FF" unless key
      c = Colour.parse(key.value, "skinparam hyperlinkColor", key.line_number)
      raise Refused.new("skinparam hyperlinkColor #{key.value.strip}", key.line_number) if c == Colour::NONE
      c
    end

    # Whether a link is underlined: with no `skinparam hyperlinkUnderline`,
    # or the last one `true` in any case or holding an ASCII digit 1 to 9
    # (`1`, `-1`, `1.5`, `0x1`, `1e2`, `99999999999`); not for `false`,
    # `yes`, `0`, `00` or a full-width `１` (1.2026.8, 2026-11-08,
    # burl-support-3's 42 values). `FromSkinparamToStyle` makes `false`
    # "0" and `true` "1" and passes any other value as written to
    # `HyperlinkUnderlineThickness`, whose `ValueImpl` keeps only the
    # digits '0'-'9' and parses them (read by burl-support-3 with javap).
    def hyperlink_underline? : Bool
      v = nil
      @diagram.elements.each { |el| v = el.value.strip if el.is_a?(Skinparam) && el.normalized_key == "hyperlinkunderline" }
      v.nil? || v.downcase == "true" || v.matches?(/[1-9]/)
    end
  end

  DiagramChecks.accept_skinparam("hyperlinkcolor")
  DiagramChecks.accept_skinparam("hyperlinkunderline")
end
