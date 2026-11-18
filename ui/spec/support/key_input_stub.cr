require "../../src/burl_ui/keymap"

# A scripted frame for the keymap specs: these keys went down, with these
# modifiers held. The frame a key goes down is a repeat frame too
# (`KeyRepeat#repeated?`), so `repeated?` answers as `pressed?` does.
class KmStubInput
  include Burl::UI::Keys::KeyInput

  def initialize(@keys : Array(Burl::UI::Keys::Key), @held : Burl::UI::Keys::Mods)
  end

  def pressed?(key : Burl::UI::Keys::Key) : Bool
    @keys.includes?(key)
  end

  def repeated?(key : Burl::UI::Keys::Key) : Bool
    @keys.includes?(key)
  end

  def mods : Burl::UI::Keys::Mods
    @held
  end
end

# "accel+shift+Z" is Z with Accel and Shift held. More than one key may
# follow the modifiers ("Up+Down"), all going down in the same frame.
def km_chord(text : String) : {Array(Burl::UI::Keys::Key), Burl::UI::Keys::Mods}
  held = Burl::UI::Keys::Mods::None
  keys = [] of Burl::UI::Keys::Key
  text.split('+').each do |part|
    if mod = Burl::UI::Keys::Mods.parse?(part)
      held |= mod
    else
      keys << Burl::UI::Keys::Key.parse(part)
    end
  end
  {keys, held}
end
