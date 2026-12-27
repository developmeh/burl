# A body need not be UTF-8: a column stores the bytes it is given. Every
# pattern in a program that reads markdown is compiled to match around
# such bytes. The bytes themselves stay as they are.
module Regex::PCRE2
  private def pcre2_compile_options(options)
    previous_def | LibPCRE2::MATCH_INVALID_UTF
  end
end
