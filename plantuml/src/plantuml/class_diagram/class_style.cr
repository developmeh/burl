module PlantUML::ClassDiagram
  # What a class page draws of its `<style>` (formal-spec 14 S35; plan 2216 C8c), read
  # through the shared `PlantUML::StyleSheet` as the sequence page reads its own
  # (`Render::SeqStyle`): each element's query, every property it does not draw refused
  # by name, so a page never draws a style it ignores by accident. Drawn: a class
  # stereotype's `FontColor` and `FontSize`, and a package's `MaximumWidth`.
  class ClassStyle
    BASE  = %w(root element classdiagram)
    PAGE  = [%w(root document classdiagram)] + %w(title header footer caption legend).map { |n| %w(root document classdiagram) + [n] }
    QUERY = {"class" => %w(class), "arrow" => %w(arrow), "note" => %w(note), "package" => %w(package)}
    DRAWN = {"package" => %w(MaximumWidth)}

    getter package_wrap : Float64?
    @stereo = {} of String => Hash(String, String)

    def initialize(g : Graph)
      sheet = g.diagram.style_sheet
      return if sheet.rules.empty?
      PAGE.each { |q| sheet.resolve(q).each_key { |k| raise Render::Refused.new("a <style> #{k} on the page in a class diagram") } }
      stereos = g.entities.compact_map(&.stereotype).uniq!
      QUERY.each do |kind, names|
        ([nil] + stereos).each do |st|
          sheet.resolve(BASE + names, [st].compact).each do |k, v|
            raise Render::Refused.new("a <style> #{k} on a #{kind} in a class diagram") unless DRAWN[kind]?.try(&.includes?(k))
            @package_wrap = StyleSheet.number(v) || raise Render::Refused.new("a <style> package #{k} #{v}") if kind == "package"
          end
        end
      end
      stereos.each do |st|
        props = sheet.resolve(BASE + %w(class stereotype), [st])
        props.each_key { |k| raise Render::Refused.new("a <style> #{k} on a stereotype in a class diagram") unless k.in?("FontColor", "FontSize") }
        @stereo[st] = props
      end
    end

    # A class stereotype's ink and size from the style, or nil.
    def stereo_ink(st : String?) : String?
      st.try { |s| @stereo[s]?.try(&.["FontColor"]?) }.try { |v| Render::Colour.parse(v, "a <style> stereotype FontColor") }
    end

    def stereo_size(st : String?) : Float64?
      st.try { |s| @stereo[s]?.try(&.["FontSize"]?) }.try { |v| StyleSheet.number(v) || raise Render::Refused.new("a <style> stereotype FontSize #{v}") }
    end
  end
end
