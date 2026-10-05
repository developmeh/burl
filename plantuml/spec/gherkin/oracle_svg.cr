# A reader for the SVG the oracle writes, and only for that.
#
# PlantUML's SVG is machine-written: one element per tag, every
# attribute double-quoted, no CDATA, text only inside `<text>` and
# `<title>`. That is regular enough to tokenise with one pattern, and
# doing so keeps libxml2 out of a check whose whole job is to be cheap
# to trust. A tag the pattern does not recognise raises rather than
# being skipped: a document read half-way would answer every step about
# the half that was read.
module OracleSvg
  class Error < Exception
  end

  class Node
    getter name : String
    getter attrs : Hash(String, String)
    getter children = [] of Node
    getter parent : Node?
    property text = ""

    def initialize(@name, @attrs, @parent)
    end

    def [](key : String) : String
      @attrs[key]? || raise Error.new("<#{@name}> has no #{key}= (#{@attrs.keys.join(", ")})")
    end

    def []?(key : String) : String?
      @attrs[key]?
    end

    def classes : Array(String)
      (@attrs["class"]? || "").split
    end

    # The value of one property inside `style="a:b;c:d"`.
    def style(property : String) : String?
      (@attrs["style"]? || "").split(';').each do |pair|
        k, _, v = pair.partition(':')
        return v if k.strip == property
      end
      nil
    end

    def each_descendant(&block : Node ->) : Nil
      @children.each do |child|
        block.call(child)
        child.each_descendant(&block)
      end
    end

    def descendants(name : String) : Array(Node)
      found = [] of Node
      each_descendant { |n| found << n if n.name == name }
      found
    end

    def f(key : String) : Float64
      self[key].to_f
    end
  end

  ORACLE_SVG_TOKEN = /<\?.*?\?>|<!--.*?-->|<(\/?)([A-Za-z][\w:-]*)((?:\s+[\w:-]+="[^"]*")*)\s*(\/?)>|([^<]+)/m
  ORACLE_SVG_ATTR  = /([\w:-]+)="([^"]*)"/

  def self.parse(source : String) : Node
    root = Node.new("#document", {} of String => String, nil)
    current = root
    consumed = 0
    source.scan(ORACLE_SVG_TOKEN) do |m|
      raise Error.new("unreadable SVG at char #{consumed}: #{source[consumed, 40].inspect}") unless m.begin == consumed
      consumed = m.end
      if text = m[5]?
        current.text += decode(text) if current.name.in?("text", "title")
        next
      end
      next unless name = m[2]?
      if m[1] == "/"
        raise Error.new("</#{name}> closes <#{current.name}>") unless current.name == name
        current = current.parent || raise Error.new("</#{name}> closes the document")
        next
      end
      attrs = {} of String => String
      m[3].scan(ORACLE_SVG_ATTR) { |a| attrs[a[1]] = decode(a[2]) }
      node = Node.new(name, attrs, current)
      current.children << node
      current = node unless m[4] == "/"
    end
    raise Error.new("unreadable SVG at char #{consumed}") unless consumed == source.size
    raise Error.new("<#{current.name}> is never closed") unless current == root
    root.children.find(&.name.==("svg")) || raise Error.new("no <svg> element")
  end

  def self.decode(text : String) : String
    text.gsub(/&(#x[0-9A-Fa-f]+|#\d+|lt|gt|amp|quot|apos);/) do |_, m|
      case code = m[1]
      when "lt"   then "<"
      when "gt"   then ">"
      when "amp"  then "&"
      when "quot" then "\""
      when "apos" then "'"
      else
        code.starts_with?("#x") ? code[2..].to_i(16).chr.to_s : code[1..].to_i.chr.to_s
      end
    end
  end
end
