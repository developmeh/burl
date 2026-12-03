require "burl-md/wiki_links"

module Burl
  # The `[[link]]` grammar lives in burl-md, so the recipe language
  # (burl-recipe) reads links with the same lexer the backend does
  # (ADR-0064, section 9). The alias keeps every `Burl::WikiLinks` and
  # `WikiLinks::Ref` here unchanged: calls, nested types, constants and
  # `case ... in` all resolve through it (measured with Crystal 1.21.0
  # on 2026-12-03). Reopening `module WikiLinks` here compiles and adds
  # to burl-md's module from the backend, out of reach of burl-md's own
  # specs and its layering rule, so a new link helper goes into burl-md.
  alias WikiLinks = BurlMd::WikiLinks
end
