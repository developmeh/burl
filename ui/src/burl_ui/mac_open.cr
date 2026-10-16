module Burl
  module UI
    # How macOS hands burl a document or a URL (#111, under epic #520).
    #
    # PARTLY VERIFIED ON macOS. Written blind on Paul's instruction ("write
    # it blind", 2026-09-23) and cross-compiled for aarch64-apple-darwin on
    # Linux. Paul has since run it on his Mac: clicking a `burl://` link
    # works, which exercises `application:openURLs:` (2026-10-06, "it
    # works"). Double-clicking a `.burl` in Finder and dropping one on the
    # Dock go through `application:openFiles:` and have NOT been tried.
    # Every other claim below about Cocoa's behaviour is read from Apple's
    # documentation and GLFW's source, not measured.
    #
    # ## The problem #111 found
    #
    # macOS never passes a double-clicked `.burl`, a Dock drop, or a
    # clicked `burl://` link in `argv`. It sends an Apple Event to the
    # `NSApplication` delegate -- `application:openFiles:` for documents,
    # `application:openURLs:` for URLs -- and the delegate is GLFW's
    # `GLFWApplicationDelegate`, inside raylib, which implements neither.
    # So declaring the document type and the URL scheme in `Info.plist`
    # alone would launch burl on an empty in-memory database while the
    # clicked file sat untouched, which looks like data loss. That is why
    # the plist has not claimed either until now.
    #
    # ## What this does
    #
    # Adds the two methods to GLFW's own delegate CLASS through the
    # Objective-C runtime (`class_addMethod`), before `InitWindow`. No
    # Objective-C is compiled -- there is no darwin toolchain for that on
    # the machines this is built on -- and GLFW's delegate stays the
    # delegate, so everything it already does is untouched. Before
    # `InitWindow` matters: a launch-time document arrives while GLFW is
    # finishing launching, inside `InitWindow`, and a method added after
    # that would miss the one event that started the app.
    #
    # Each method only QUEUES what it was given. `ui.cr` drains the queue
    # once per frame and hands each entry to `App#receive_os_open!`, the
    # same place a Linux argv or handoff line ends up, so the platforms
    # differ only in how a string arrives.
    #
    # ## Which way it fails
    #
    # If GLFW's delegate class is not found, or `class_addMethod` refuses
    # (a method of that name already exists), `.install` returns false,
    # one line goes to stderr, and burl behaves exactly as it did before:
    # the plist would then claim a type the app cannot receive, which is
    # the #111 hazard -- so that line is what to look for on a Mac if a
    # double-click opens an empty burl.
    module MacOpen
      @@pending = [] of String

      # Everything delivered since the last call, oldest first.
      def self.take : Array(String)
        taken = @@pending
        @@pending = [] of String
        taken
      end

      # For the delegate methods, and for specs on any platform.
      def self.enqueue(entry : String) : Nil
        @@pending << entry unless entry.empty?
      end

      # GLFW's delegate class name, from its `cocoa_init.m`.
      DELEGATE_CLASS = "GLFWApplicationDelegate"

      {% if flag?(:darwin) %}
        # `objc_msgSend` has no single C type -- each call site must use
        # the prototype of the method it sends -- so it is looked up once
        # and cast per shape rather than declared as a `fun`.
        @@msg_send : Void* = Pointer(Void).null

        def self.install : Bool
          cls = LibObjCRuntime.objc_getClass(DELEGATE_CLASS)
          if cls.null?
            STDERR.puts "burl: #{DELEGATE_CLASS} not found; a double-clicked .burl or a burl:// link cannot reach this burl (#111)"
            return false
          end
          @@msg_send = LibC.dlsym(LibC::RTLD_DEFAULT, "objc_msgSend")
          return false if @@msg_send.null?

          open_urls = ->(_self : Void*, _cmd : Void*, _app : Void*, urls : Void*) do
            # Nothing may unwind out of a Cocoa callback into C.
            begin
              MacOpen.each_in(urls) { |url| MacOpen.enqueue(MacOpen.string_of(MacOpen.send_id(url, "absoluteString"))) }
            rescue ex
              STDERR.puts "burl: application:openURLs: #{ex.message}"
            end
            nil
          end
          open_files = ->(_self : Void*, _cmd : Void*, app : Void*, files : Void*) do
            begin
              MacOpen.each_in(files) { |path| MacOpen.enqueue(MacOpen.string_of(path)) }
            rescue ex
              STDERR.puts "burl: application:openFiles: #{ex.message}"
            end
            # NSApplicationDelegateReplySuccess = 0. Documented as owed
            # for `openFiles:`; without it macOS may report the open as
            # failed to whoever asked.
            MacOpen.send_reply(app, 0_u64)
            nil
          end

          added_urls = LibObjCRuntime.class_addMethod(cls,
            LibObjCRuntime.sel_registerName("application:openURLs:"), open_urls.pointer, "v@:@@")
          added_files = LibObjCRuntime.class_addMethod(cls,
            LibObjCRuntime.sel_registerName("application:openFiles:"), open_files.pointer, "v@:@@")
          unless added_urls && added_files
            STDERR.puts "burl: could not add the open handlers to #{DELEGATE_CLASS} " \
                        "(urls #{added_urls}, files #{added_files}); see #111"
          end
          added_urls && added_files
        end

        # Each element of an `NSArray`, by `count` and `objectAtIndex:`.
        def self.each_in(array : Void*, & : Void* ->) : Nil
          return if array.null?
          count = Proc(Void*, Void*, UInt64).new(@@msg_send, Pointer(Void).null)
            .call(array, LibObjCRuntime.sel_registerName("count"))
          at = Proc(Void*, Void*, UInt64, Void*).new(@@msg_send, Pointer(Void).null)
          count.times do |i|
            yield at.call(array, LibObjCRuntime.sel_registerName("objectAtIndex:"), i.to_u64)
          end
        end

        # `[receiver selector]` for a method taking nothing and returning
        # an object.
        def self.send_id(receiver : Void*, selector : String) : Void*
          return Pointer(Void).null if receiver.null?
          Proc(Void*, Void*, Void*).new(@@msg_send, Pointer(Void).null)
            .call(receiver, LibObjCRuntime.sel_registerName(selector))
        end

        # An `NSString`, as a Crystal `String` ("" for nil).
        def self.string_of(nsstring : Void*) : String
          utf8 = send_id(nsstring, "UTF8String")
          utf8.null? ? "" : String.new(utf8.as(UInt8*))
        end

        def self.send_reply(app : Void*, reply : UInt64) : Nil
          return if app.null?
          Proc(Void*, Void*, UInt64, Void).new(@@msg_send, Pointer(Void).null)
            .call(app, LibObjCRuntime.sel_registerName("replyToOpenOrPrint:"), reply)
        end
      {% else %}
        # Every other platform receives these through argv and the
        # handoff socket; there is nothing to install.
        def self.install : Bool
          false
        end
      {% end %}
    end
  end
end

{% if flag?(:darwin) %}
  @[Link("objc")]
  lib LibObjCRuntime
    fun objc_getClass(name : UInt8*) : Void*
    fun sel_registerName(name : UInt8*) : Void*
    fun class_addMethod(cls : Void*, name : Void*, imp : Void*, types : UInt8*) : Bool
  end
{% end %}
