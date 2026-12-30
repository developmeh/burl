module BurlMd
  # What a `{review}` mark covers (plan 3233).
  enum ReviewScope
    Section # a heading's: the heading and what is under it
    Block   # on a code block's first line: the whole block
    Line    # any other line's: that line
  end

  # What the mark's text says.
  enum ReviewWord
    Requested # `{review}`
    Stale     # `{review stale}`, closed with no sign-off
    Approved  # `{approved on <computer> <date> <code>}`
  end

  # Where a review stands. The first three are the mark's word, holding.
  enum ReviewState
    Waiting
    Signed
    Stale
    Dead         # the written code is not what is covered now
    Unchecked    # a picture's bytes are not in this copy
    Unreviewable # a picture the notebook does not hold
  end

  # Why a picture has no digest.
  enum PictureGap
    NotHere # the notebook knows it, this copy does not hold its bytes
    NotHeld # a web address, a shortcut, a missing file
  end

  # One mark in a note. Lines are 0-based, `first` and `last` the covered
  # ones; `from...to` is the mark's place in `line`, in characters.
  record Review,
    line : Int32,
    first : Int32,
    last : Int32,
    scope : ReviewScope,
    word : ReviewWord,
    state : ReviewState,
    code : String?,
    by : String?,
    date : String?,
    from : Int32,
    to : Int32,
    # The code of what is covered now; nil when a picture has no digest.
    fingerprint : String?,
    # The destinations of the pictures on the covered lines, in order.
    pictures : Array(String)
end
