module Burl
  module UI
    # Reopened here, raylib-free, so the face selector is logic the spec
    # build can reach -- the same split `fonts_charset.cr` makes and for
    # the same reason (#272): `fonts.cr` requires raylib-cr on its first
    # line, necessarily, and `checks.burl-ui-spec` deliberately vendors
    # no raylib, so anything in that file is trapped behind a require a
    # spec can never compile.
    #
    # **This one earns the split rather than inheriting it.** `Face.for`
    # is the single face-selection mechanism #96 asks for by name --
    # `app_rich_text.cr`'s `#rich_face` and `app_body.cr`'s
    # `#token_face` are both callers of it -- so it is precisely the
    # thing that must not be re-spelled in two places, and until it
    # moved here nothing could assert that it had not been.
    #
    # Same separability rule: the moment something here wants a font
    # metric or a texture, it belongs back in `fonts.cr`.
    module Fonts
      # Which atlas a run of text is drawn from.
      #
      # **An enum rather than the `Bool` this was, and the reason is
      # arithmetic rather than taste.** Bold and not-bold are two states,
      # so a flag expressed them exactly; #64 was right to use one.
      # Adding a slanted face makes it four, and a second `Bool` beside
      # the first would spell all four while letting a caller name a
      # combination no atlas exists for. #96 says this in its own words
      # -- *"`StyledSpan#bold` would become a face selector rather than a
      # boolean, and so would `#draw_text`'s argument. That is the change
      # worth designing rather than growing a second and third `Bool`."*
      #
      # ## Four members since #96, and each one has an atlas
      #
      # The rule this type was built on is unchanged and is the reason
      # all four are here rather than three: **a member with no atlas
      # behind it resolves to some other face and draws the wrong thing
      # with nothing saying so** -- a value the type promises and the
      # renderer silently declines. So `BoldOblique` is a real fourth
      # atlas, not bold-italic quietly rendering as one of its halves.
      #
      # All four faces ship in the `pkgs.dejavu_fonts` store path the
      # other two already come from, so the closure does not grow. Four
      # resident GL textures rather than two costs well under a
      # megabyte: `CODEPOINTS` is 131 glyphs at `BASE_FONT_SIZE` (20).
      #
      # **The compiler enumerates the CONSUMERS, not the producers.**
      # Every `case` over this in `App` is exhaustive (`in`, not
      # `when`), so widening it made the three resolvers a compile error
      # -- which is the completeness guarantee a grep cannot give, and
      # is what #543's face-selector commit bought. It says nothing
      # about the sites that *choose* a face: a ternary picking between
      # two members keeps compiling once there are four. Those were
      # found by grep and they are the ones that had to learn oblique.
      #
      # ## Not `RichText::Span#bold`, which stays a `Bool`
      #
      # That field is **stored** -- it is `rich_spans` JSON on disk and
      # in the merkle -- and it records that somebody pressed B, not
      # which atlas answers. An intent and a resolution are different
      # facts, and only the second one is a face. Widening the stored
      # field would change a serialised format for no gain; `#rich_color`
      # and its sibling are where one becomes the other.
      enum Face
        Regular
        Bold
        Oblique
        BoldOblique

        # The one face-selection mechanism #96 asks for by name, so
        # markdown and richtext cannot drift into two answers for the
        # same pair of intents. `app_markdown.cr` reaches it through
        # `#with_bold`/`#with_oblique` because its styles arrive nested;
        # `app_rich_text.cr` calls this directly because a span carries
        # both flags at once.
        def self.for(bold : Bool, italic : Bool) : Face
          if bold
            italic ? BoldOblique : Bold
          else
            italic ? Oblique : Regular
          end
        end

        # **Combining rather than replacing, which is a fix and not only
        # a convenience.** Inline styles nest -- `*a **b** c*` is an
        # emphasis containing a strong -- and before this the inner
        # style passed its own member, so the outer one was discarded.
        # With two members that was invisible: bold-inside-emphasis and
        # bold alone are the same face. With four it is the difference
        # between `BoldOblique` and `Bold`, and the nesting is what
        # decides.
        def with_bold : Face
          Face.for(true, slanted?)
        end

        def with_oblique : Face
          Face.for(weighted?, true)
        end

        # `weighted?`/`slanted?`, **not `bold?`/`oblique?`**, and the
        # names are load-bearing rather than stylistic. Crystal
        # generates a predicate per enum member, so `Bold` already
        # defines `#bold?` meaning *is exactly this member* -- and every
        # `case ... in .bold?` in `App` is that generated one. Declaring
        # a `#bold?` here would override it silently, quietly widening
        # each resolver arm to "bold or bold-oblique" and taking the
        # exhaustiveness check with it. A collision the compiler does
        # not report, because an override is a legal thing to write.
        def weighted? : Bool
          bold? || bold_oblique?
        end

        def slanted? : Bool
          oblique? || bold_oblique?
        end
      end
    end
  end
end
