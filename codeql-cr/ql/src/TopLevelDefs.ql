/**
 * @name Top-level defs
 * @description Every def directly in a file's body, with its file and line.
 * @kind table
 * @id crystal/top-level-defs
 */

import Crystal

from TopLevelDef d, Location l
where l = d.getLocation()
select l.getFile().getRelativePath() as file, l.getStartLine() as line, d.getName() as name
order by file, line
