# The key codes a binding can name, split out of `keymap.cr` so that file
# stays under the shape limit (plan 1591).
module Burl
  module Keys
    # The key codes are raylib's (GLFW's), so the adapter converts with
    # `Raylib::KeyboardKey.new(key.value)` and no lookup table.
    enum Key
      # Every key a binding can name (plan 1501 slice 3-1): the printable
      # keys, the editing and motion keys, F1 to F12 and the keypad. The
      # modifiers, locks and menu keys are not bindable.
      Space        =  32
      Apostrophe   =  39
      Comma        =  44
      Minus        =  45
      Period       =  46
      Slash        =  47
      Zero         =  48
      One          =  49
      Two          =  50
      Three        =  51
      Four         =  52
      Five         =  53
      Six          =  54
      Seven        =  55
      Eight        =  56
      Nine         =  57
      Semicolon    =  59
      Equal        =  61
      A            =  65
      B            =  66
      C            =  67
      D            =  68
      E            =  69
      F            =  70
      G            =  71
      H            =  72
      I            =  73
      J            =  74
      K            =  75
      L            =  76
      M            =  77
      N            =  78
      O            =  79
      P            =  80
      Q            =  81
      R            =  82
      S            =  83
      T            =  84
      U            =  85
      V            =  86
      W            =  87
      X            =  88
      Y            =  89
      Z            =  90
      LeftBracket  =  91
      Backslash    =  92
      RightBracket =  93
      Grave        =  96
      Escape       = 256
      Enter        = 257
      Tab          = 258
      Backspace    = 259
      Insert       = 260
      Delete       = 261
      Right        = 262
      Left         = 263
      Down         = 264
      Up           = 265
      PageUp       = 266
      PageDown     = 267
      Home         = 268
      End          = 269
      F1           = 290
      F2           = 291
      F3           = 292
      F4           = 293
      F5           = 294
      F6           = 295
      F7           = 296
      F8           = 297
      F9           = 298
      F10          = 299
      F11          = 300
      F12          = 301
      Kp0          = 320
      Kp1          = 321
      Kp2          = 322
      Kp3          = 323
      Kp4          = 324
      Kp5          = 325
      Kp6          = 326
      Kp7          = 327
      Kp8          = 328
      Kp9          = 329
      KpDecimal    = 330
      KpDivide     = 331
      KpMultiply   = 332
      KpSubtract   = 333
      KpAdd        = 334
      KpEnter      = 335
      KpEqual      = 336
    end
  end
end
