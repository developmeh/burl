require "raylib-widgets/line_edit"
require "raylib-widgets/file_browser"
require "burl-backend/burl/router/settings"
require "burl-backend/burl/router/control"

module Burl
  module UI
    module RouterWindow
      # The "Attach a notebook" form of frame router-2 (plan 1629, ROUTER-4b;
      # REVIEW 1633): a file path, the name it will be served under, and what
      # the service said when it refused. Plain Crystal over two `LineEdit`s
      # and no raylib, so what it does is a `crystal spec` and the drawing is
      # a render scenario; the keys and the mouse that drive it are in
      # `router.cr`.
      #
      # The name follows the path until a person edits it: choosing
      # `garden.burl` offers `garden`, and typing a name of their own stops
      # that. The service makes the same name when none is sent
      # (`Settings.suggested_name`), and the form always sends the one it
      # shows, so what is drawn is what is attached.
      class AttachForm
        FOCUS_PATH = :path
        FOCUS_NAME = :name

        getter path : RaylibWidgets::LineEdit
        getter name : RaylibWidgets::LineEdit
        getter error : String?
        property focus : Symbol
        # The file browser "Choose..." opened over the form, while it is open, and what to show as its
        # directory when a scenario must not draw the checkout it ran in.
        getter browser : RaylibWidgets::FileBrowser? = nil
        property browser_label : String? = nil

        def initialize(path : String = "", name : String? = nil, @error : String? = nil, @focus : Symbol = FOCUS_PATH)
          @path = RaylibWidgets::LineEdit.new(path)
          @path.move_end
          @name_edited = !name.nil?
          @name = RaylibWidgets::LineEdit.new(name || (Burl::Router::Settings.suggested_name(path) || ""))
          @name.move_end
        end

        # The field that has the keyboard.
        def field : RaylibWidgets::LineEdit
          @focus == FOCUS_NAME ? @name : @path
        end

        # A key or paste went into the focused field: the name follows the
        # path unless it has been edited, and a refusal that was about the
        # old text is gone.
        def edited! : Nil
          if @focus == FOCUS_NAME
            @name_edited = true
          else
            @name.set(Burl::Router::Settings.suggested_name(@path.text) || "") unless @name_edited
          end
          @error = nil
        end

        # "Choose...": opens the browser on notebook files, in the directory of the typed path when that is
        # one, and otherwise in `fallback`.
        def choose!(fallback : String) : Nil
          typed = File.dirname(@path.text)
          @browser = RaylibWidgets::FileBrowser.new(!@path.empty? && Dir.exists?(typed) ? typed : fallback)
        end

        def close_browser! : Nil
          @browser = nil
          @browser_label = nil
        end

        # Activates the browser's selection: a folder is gone into and the browser stays open (false); a
        # notebook file fills the path, the name follows it unless a person typed one, and the browser closes
        # (true).
        def pick! : Bool
          return false unless browser = @browser
          return false unless picked = browser.activate
          @focus = FOCUS_PATH
          @path.set(picked)
          edited!
          close_browser!
          true
        end

        def toggle_focus! : Nil
          @focus = @focus == FOCUS_PATH ? FOCUS_NAME : FOCUS_PATH
        end

        # The part of the address the notebook will be served at, under the
        # form's name field.
        def address : String
          @name.empty? ? "" : "/n/#{@name.text}/"
        end

        def ready? : Bool
          !@path.empty? && !@name.empty?
        end

        def refuse!(message : String) : Nil
          @error = message
        end

        # The attach command's arguments, as the control socket takes them.
        def attach_args : Hash(String, String)
          {"path" => @path.text, "name" => @name.text}
        end

        # Sends the attach, and says whether it went. `send` is the control
        # call (it raises `Burl::Router::Refused` with the service's own
        # sentence, or `Down` or `Slow` when none answers); a failure stays
        # in the form, in words, and a form that is not ready says what is
        # missing and sends nothing.
        def submit!(& : Hash(String, String) -> _) : Bool
          unless ready?
            refuse!(@path.empty? ? "Give the notebook file to attach." : "Give it a name: it is the part of the address after /n/.")
            return false
          end
          yield attach_args
          true
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          refuse!(ex.message.to_s)
          false
        end
      end
    end
  end
end
