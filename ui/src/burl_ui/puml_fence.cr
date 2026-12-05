require "digest/sha256"
require "./inline_images"

module Burl
  module UI
    # A PlantUML fence's identity for the picture caches (plan 1591). A
    # fence has no attachment, so `InlineImages::Key.for` does not fit: its
    # key is a digest of its text. A fence edited and left is new text and
    # so a new key, and two notes holding the same fence share one picture.
    #
    # The key's `note_id` is 0, which no note has, so a fence never shares
    # a key with an attachment.
    module PumlFence
      # What the waiting box and the drawn-image record name a fence by.
      LABEL = "plantuml"

      # The languages a fence may be tagged with to draw as a diagram.
      LANGUAGES = {"plantuml", "puml"}

      # Whether a fence tagged `language` draws as a diagram.
      def self.fence?(language : String?) : Bool
        !language.nil? && LANGUAGES.includes?(language.downcase)
      end

      # The participant kinds whose boxes take the scheme's band (the
      # shard's own `Render::Skin::KINDS`).
      KINDS = %w(participant actor boundary control collections database entity queue)

      # Slice 3 (REVIEW 1592 D): skinparams from the notebook's scheme, as
      # `#rrggbb`: the page behind the diagram, the text and arrows, the
      # boxes' band, and the lines that border them. Written ahead of the
      # fence's own lines (`.skinned`), so a skinparam the fence sets
      # itself comes later and wins.
      def self.skin(page : String, text : String, band : String, line : String) : String
        String.build do |io|
          io << "skinparam backgroundColor " << page << '\n'
          io << "skinparam defaultFontColor " << text << '\n'
          io << "skinparam arrowColor " << text << '\n'
          io << "skinparam sequenceLifeLineBorderColor " << line << '\n'
          KINDS.each do |kind|
            io << "skinparam " << kind << "BackgroundColor " << band << '\n'
            io << "skinparam " << kind << "BorderColor " << line << '\n'
          end
        end
      end

      # The 0-based line the skin goes in at: after a first `@startuml`
      # line, which must stay first, or else at the top.
      def self.skin_at(source : String) : Int32
        source.lstrip.starts_with?("@start") ? 1 : 0
      end

      # The fence's text with `skin` in it, as the shard is handed it.
      def self.skinned(skin : String, source : String) : String
        at = skin_at(source)
        return skin + source if at == 0
        newline = source.index('\n') || return source + "\n" + skin
        source[0..newline] + skin + source[(newline + 1)..]
      end

      # A line the shard named in the skinned text, as a line of the fence:
      # unchanged above the skin, nil inside it, and moved up past it below.
      def self.fence_line(line : Int32?, skin : String, source : String) : Int32?
        return nil unless line
        at = skin_at(source)
        n = skin.count('\n')
        return line if line <= at
        line <= at + n ? nil : line - n
      end

      def self.key(source : String) : InlineImages::Key
        InlineImages::Key.new(note_id: 0_i64, filename: "#{LABEL}:#{Digest::SHA256.hexdigest(source)}",
          size: source.bytesize.to_i64, created_at: "")
      end
    end
  end
end
