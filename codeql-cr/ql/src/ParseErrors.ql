/**
 * @name Parse errors
 * @description Every file the extractor could not parse, with the parser's message.
 * @kind table
 * @id crystal/parse-errors
 */

import Crystal

from ParseError e, Location l
where l = e.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, e.getMessage() as message
