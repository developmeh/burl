# The `codeql-cr-extractor` command. tools/index-files.sh in the pack runs
# it as `codeql-cr-extractor extract --file-list ...`.
require "./codeql_cr"

exit CodeqlCr.main(ARGV)
