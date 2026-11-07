module PlantUML::Render
  class Skin
    # C4_Sequence's keys that draw nothing in a sequence diagram (plan 318
    # RND-1, note 512, burl-p8, 2026-10-15; re-measured by burl-44 on
    # 2026-10-16, each set alone at a contrasting value on a diagram with a
    # participant, actor, database and queue of C4's stereotypes, two
    # stereotyped boxes, a wrapped label, a note and a legend: all 137
    # byte for byte the plain SVG, where four controls, a participant's and
    # a box stereotype's fill and a participant's font size, all moved).
    # That diagram held no group. On 11 diagrams with groups (burl-support,
    # 2026-11-06) these 136 still draw nothing, and the 137th,
    # `packageBackgroundColor`, fills the groups: it is `PACKAGE_FILL`,
    # below, not one of these.
    #
    # In note 512's words, **"no effect found in sequence diagrams: the
    # element kinds they style (rectangle, person, package) don't occur
    # there, and box stereotypes aren't drawn"**. They are not proven
    # inert: 1.2026.8 has no rectangle, person or package element in a
    # sequence diagram to show an effect on. The twelve `sequencebox<<st>>`
    # keys of RND-1's 149 (`BorderStyle`, `StereotypeFontColor`) are
    # `BOX_STEREO_IGNORED`'s, re-measured with box stereotypes read
    # (RND-3a, note 549). Normalised keys (`Skinparam.normalize`).
    C4_IGNORED = Set{
      # rectangle (80)
      "rectanglebackgroundcolor<<boundary>>",
      "rectanglebackgroundcolor<<component>>",
      "rectanglebackgroundcolor<<container>>",
      "rectanglebackgroundcolor<<containerboundary>>",
      "rectanglebackgroundcolor<<enterpriseboundary>>",
      "rectanglebackgroundcolor<<externalcomponent>>",
      "rectanglebackgroundcolor<<externalcontainer>>",
      "rectanglebackgroundcolor<<externalperson>>",
      "rectanglebackgroundcolor<<externalsystem>>",
      "rectanglebackgroundcolor<<legendarea>>",
      "rectanglebackgroundcolor<<person>>",
      "rectanglebackgroundcolor<<system>>",
      "rectanglebackgroundcolor<<systemboundary>>",
      "rectanglebordercolor<<boundary>>",
      "rectanglebordercolor<<component>>",
      "rectanglebordercolor<<container>>",
      "rectanglebordercolor<<containerboundary>>",
      "rectanglebordercolor<<enterpriseboundary>>",
      "rectanglebordercolor<<externalcomponent>>",
      "rectanglebordercolor<<externalcontainer>>",
      "rectanglebordercolor<<externalperson>>",
      "rectanglebordercolor<<externalsystem>>",
      "rectanglebordercolor<<legendarea>>",
      "rectanglebordercolor<<person>>",
      "rectanglebordercolor<<system>>",
      "rectanglebordercolor<<systemboundary>>",
      "rectangleborderstyle<<boundary>>",
      "rectangleborderstyle<<containerboundary>>",
      "rectangleborderstyle<<enterpriseboundary>>",
      "rectangleborderstyle<<systemboundary>>",
      "rectanglediagonalcorner<<boundary>>",
      "rectanglediagonalcorner<<component>>",
      "rectanglediagonalcorner<<container>>",
      "rectanglediagonalcorner<<containerboundary>>",
      "rectanglediagonalcorner<<enterpriseboundary>>",
      "rectanglediagonalcorner<<externalcomponent>>",
      "rectanglediagonalcorner<<externalcontainer>>",
      "rectanglediagonalcorner<<externalperson>>",
      "rectanglediagonalcorner<<externalsystem>>",
      "rectanglediagonalcorner<<person>>",
      "rectanglediagonalcorner<<system>>",
      "rectanglediagonalcorner<<systemboundary>>",
      "rectanglefontcolor<<boundary>>",
      "rectanglefontcolor<<component>>",
      "rectanglefontcolor<<container>>",
      "rectanglefontcolor<<containerboundary>>",
      "rectanglefontcolor<<enterpriseboundary>>",
      "rectanglefontcolor<<externalcomponent>>",
      "rectanglefontcolor<<externalcontainer>>",
      "rectanglefontcolor<<externalperson>>",
      "rectanglefontcolor<<externalsystem>>",
      "rectanglefontcolor<<person>>",
      "rectanglefontcolor<<system>>",
      "rectanglefontcolor<<systemboundary>>",
      "rectangleroundcorner<<boundary>>",
      "rectangleroundcorner<<component>>",
      "rectangleroundcorner<<container>>",
      "rectangleroundcorner<<containerboundary>>",
      "rectangleroundcorner<<enterpriseboundary>>",
      "rectangleroundcorner<<externalcomponent>>",
      "rectangleroundcorner<<externalcontainer>>",
      "rectangleroundcorner<<externalperson>>",
      "rectangleroundcorner<<externalsystem>>",
      "rectangleroundcorner<<person>>",
      "rectangleroundcorner<<system>>",
      "rectangleroundcorner<<systemboundary>>",
      "rectanglestereotypefontcolor<<boundary>>",
      "rectanglestereotypefontcolor<<component>>",
      "rectanglestereotypefontcolor<<container>>",
      "rectanglestereotypefontcolor<<containerboundary>>",
      "rectanglestereotypefontcolor<<enterpriseboundary>>",
      "rectanglestereotypefontcolor<<externalcomponent>>",
      "rectanglestereotypefontcolor<<externalcontainer>>",
      "rectanglestereotypefontcolor<<externalperson>>",
      "rectanglestereotypefontcolor<<externalsystem>>",
      "rectanglestereotypefontcolor<<person>>",
      "rectanglestereotypefontcolor<<system>>",
      "rectanglestereotypefontcolor<<systemboundary>>",
      "rectanglestereotypefontsize",
      "rectanglestereotypefontsize<<boundary>>",
      # person (49)
      "personbackgroundcolor<<boundary>>",
      "personbackgroundcolor<<component>>",
      "personbackgroundcolor<<container>>",
      "personbackgroundcolor<<containerboundary>>",
      "personbackgroundcolor<<enterpriseboundary>>",
      "personbackgroundcolor<<externalcomponent>>",
      "personbackgroundcolor<<externalcontainer>>",
      "personbackgroundcolor<<externalperson>>",
      "personbackgroundcolor<<externalsystem>>",
      "personbackgroundcolor<<person>>",
      "personbackgroundcolor<<system>>",
      "personbackgroundcolor<<systemboundary>>",
      "personbordercolor<<boundary>>",
      "personbordercolor<<component>>",
      "personbordercolor<<container>>",
      "personbordercolor<<containerboundary>>",
      "personbordercolor<<enterpriseboundary>>",
      "personbordercolor<<externalcomponent>>",
      "personbordercolor<<externalcontainer>>",
      "personbordercolor<<externalperson>>",
      "personbordercolor<<externalsystem>>",
      "personbordercolor<<person>>",
      "personbordercolor<<system>>",
      "personbordercolor<<systemboundary>>",
      "personborderstyle<<boundary>>",
      "personborderstyle<<containerboundary>>",
      "personborderstyle<<enterpriseboundary>>",
      "personborderstyle<<systemboundary>>",
      "personfontcolor<<boundary>>",
      "personfontcolor<<component>>",
      "personfontcolor<<container>>",
      "personfontcolor<<containerboundary>>",
      "personfontcolor<<enterpriseboundary>>",
      "personfontcolor<<externalcomponent>>",
      "personfontcolor<<externalcontainer>>",
      "personfontcolor<<externalperson>>",
      "personfontcolor<<externalsystem>>",
      "personfontcolor<<person>>",
      "personfontcolor<<system>>",
      "personfontcolor<<systemboundary>>",
      "personstereotypefontcolor<<component>>",
      "personstereotypefontcolor<<container>>",
      "personstereotypefontcolor<<externalcomponent>>",
      "personstereotypefontcolor<<externalcontainer>>",
      "personstereotypefontcolor<<externalperson>>",
      "personstereotypefontcolor<<externalsystem>>",
      "personstereotypefontcolor<<person>>",
      "personstereotypefontcolor<<system>>",
      "personstereotypefontsize",
      # package (7)
      "packagefontstyle",
      "packagestereotypefontcolor",
      "packagestereotypefontcolor<<boundary>>",
      "packagestereotypefontcolor<<containerboundary>>",
      "packagestereotypefontcolor<<enterpriseboundary>>",
      "packagestereotypefontcolor<<systemboundary>>",
      "packagestereotypefontsize",
    }

    # `packageBackgroundColor` fills a group's frame: Java reads it as the
    # group style's `BackGroundColor` (`FromSkinparamToStyle.java:127` at
    # v1.2026.8), so set before the body it fills every `group`, `alt` and
    # `loop`, stereotyped or not, teoz or not (burl-support, 2026-11-06).
    # C4 writes `transparent`, which draws nothing: on 23 diagrams, 14 of
    # them with a group, each spelling of the key and of the word, before
    # and after the body, gave the plain SVG byte for byte, where `#FF0000`
    # before the body filled all 14 (lane-puml-rnd1ignore, 2026-11-06,
    # plantuml.burl note 37). So `ignored?` passes the key, and `check`
    # refuses any other value wherever it is written, until the group fill
    # is drawn.
    PACKAGE_FILL = "packagebackgroundcolor"

    # The word as `HColorSet.parseColor` reads it: one leading `#` dropped,
    # case ignored. A quoted `"transparent"` is not the word.
    def self.package_fill_transparent?(value : String) : Bool
      value.strip.lchop('#').compare("transparent", case_insensitive: true) == 0
    end
  end
end
