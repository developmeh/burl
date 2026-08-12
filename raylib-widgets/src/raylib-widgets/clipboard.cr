module RaylibWidgets
  # The one clipboard every widget in this shard shares.
  #
  # Modelled as a module-level singleton rather than a field on
  # `TextEditor` because that is what a clipboard actually is: one
  # buffer per *process*, not one per editor. burl replaces its
  # `TextEditor` instance every time the tree selection changes, so a
  # per-instance clipboard would silently lose whatever was copied the
  # moment the user clicked another note -- which is precisely the
  # gesture "copy from here, paste over there" is made of.
  #
  # The shard still has zero dependencies, raylib-cr included. Backing
  # this with the real OS clipboard is the *host application's* job:
  # it calls `.provide` once at startup with two procs (raylib's
  # `GetClipboardText`/`SetClipboardText` in burl's case, see
  # `ui/src/burl_ui/clipboard.cr`), and every widget here keeps talking
  # to plain `String`s. With nobody providing anything -- every spec in
  # this shard, and any host that never calls `.provide` -- the
  # in-process buffer below is used instead, so cut/copy/paste's
  # editing logic stays testable with no GPU, no display, and no X
  # server.
  module Clipboard
    extend self

    # The in-process buffer. Doubles as the fallback for a *provided*
    # clipboard whose read comes back empty-handed: `#write` always
    # mirrors here, so a failed OS read degrades to "the last thing
    # this process copied" rather than to nothing at all.
    @@buffer = ""
    @@reader : Proc(String?)? = nil
    @@writer : Proc(String, Nil)? = nil

    # Hand over the real clipboard. `reader` returns `nil` -- not `""`
    # -- when the system has no text to give (a foreign window owning
    # the selection with no text target, no display, a failed
    # conversion); the distinction matters, because `""` is a legal
    # clipboard content that should paste as nothing, while `nil` means
    # "ask the fallback instead."
    def provide(reader : Proc(String?), writer : Proc(String, Nil)) : Nil
      @@reader = reader
      @@writer = writer
    end

    # Back to the in-process buffer, empty. For specs, and for a host
    # tearing its window down while widgets may still be alive.
    def reset! : Nil
      @@reader = nil
      @@writer = nil
      @@buffer = ""
    end

    def provided? : Bool
      !@@reader.nil?
    end

    def read : String
      reader = @@reader
      text = reader ? reader.call : @@buffer
      normalize(text || @@buffer)
    end

    def write(text : String) : Nil
      @@buffer = text
      @@writer.try &.call(text)
    end

    # Line endings arriving from elsewhere are not this shard's line
    # endings. `TextEditor`'s model is an array of lines with no "\n"
    # in any element, and a stray "\r" would neither split a line nor
    # render as anything -- it would sit inside a line as an invisible
    # character that shifts every column measurement after it. Text
    # copied out of a browser or a Windows-authored file routinely has
    # them, so this is a normal input, not a corner case.
    private def normalize(text : String) : String
      return text unless text.includes?('\r')
      text.gsub("\r\n", "\n").gsub('\r', '\n')
    end
  end
end
