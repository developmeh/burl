package co.burl.droid

import org.json.JSONArray
import org.json.JSONObject

// Engine.bell's and Engine.questions' JSON, read into the pure models
// (BellModel, AnswerModel). org.json is Android's, so this stays out of
// the JVM-tested files, as Drawer.parse does for Engine.tree.
object EngineJson {
    fun bell(json: String): List<BellModel.Asked> {
        val arr = JSONArray(json)
        return (0 until arr.length()).map { i ->
            val o = arr.getJSONObject(i)
            val qs = o.getJSONArray("questions")
            val path = o.getJSONArray("path")
            BellModel.Asked(
                sid = o.getString("sid"),
                home = if (o.isNull("home")) null else o.getLong("home"),
                title = o.getString("title"),
                path = (0 until path.length()).map { path.getString(it) },
                updated = o.optString("updated", ""),
                questions = (0 until qs.length()).map { j ->
                    val q = qs.getJSONObject(j)
                    BellModel.Asking(q.getString("line"), q.getString("title"), q.getString("kind"), q.getInt("options"))
                })
        }
    }

    fun questions(json: String): List<AnswerModel.Open> {
        val arr = JSONArray(json)
        return (0 until arr.length()).map { i ->
            val o = arr.getJSONObject(i)
            val cs = o.getJSONArray("choices")
            AnswerModel.Open(o.getInt("index"), o.getString("line"), o.getString("title"), o.getString("kind"),
                (0 until cs.length()).map { j -> choice(cs.getJSONObject(j)) }, o.optString("words", ""))
        }
    }

    private fun choice(c: JSONObject) = AnswerModel.Choice(
        c.getString("text"), c.getBoolean("checked"), c.getBoolean("field"),
        if (c.isNull("label")) null else c.getString("label"))

    // Engine.code (PHONECODE): the bridge's prefix, then home's answer or why
    // there is none.
    fun code(said: String): CodeSheet.Told {
        if (said.startsWith("stopped:")) return CodeSheet.Told(no = CodeSheet.No.STOPPED)
        if (!said.startsWith("ok:")) return CodeSheet.Told(said = said.substringAfter(':'))
        val o = JSONObject(said.removePrefix("ok:"))
        if (o.has("no")) return CodeSheet.Told(no = CodeSheet.No.valueOf(o.getString("no").uppercase()), said = o.getString("said"),
            waited = o.optInt("waited"))
        fun seconds(field: String) = if (o.isNull(field)) null else o.getInt(field)
        return CodeSheet.Told(CodeSheet.Answer(
            if (o.isNull("code")) null else o.getString("code"), seconds("changes_in"), seconds("shows_for"),
            o.getBoolean("browser_waits"), o.getBoolean("pairing"),
            if (o.isNull("ended")) null else o.getString("ended")))
    }

    // Engine.conflictList (DROID-CONFLICT-BADGE): the notes owing answers.
    fun conflictList(json: String): List<ConflictModel.Noted> {
        val arr = JSONArray(json)
        return (0 until arr.length()).map { i ->
            val o = arr.getJSONObject(i)
            val path = o.getJSONArray("path")
            val lines = o.getJSONArray("lines")
            ConflictModel.Noted(o.getString("sid"), if (o.isNull("home")) null else o.getLong("home"), o.getString("title"),
                (0 until path.length()).map { path.getString(it) }, o.optString("updated", ""),
                (0 until lines.length()).map { j ->
                    val l = lines.getJSONObject(j)
                    ConflictModel.Owed(l.getString("line"), l.getInt("row"), l.getString("mine"))
                })
        }
    }

    // Engine.conflicts (plan 2052 PHONEQUEUE P4): the note's lines owed an
    // answer, in note order.
    fun conflicts(json: String): List<ConflictModel.Line> {
        val arr = JSONArray(json)
        return (0 until arr.length()).map { i ->
            val o = arr.getJSONObject(i)
            val vs = o.getJSONArray("versions")
            ConflictModel.Line(o.getString("line"), o.getInt("row"),
                if (o.isNull("before")) null else o.getString("before"), o.getString("mine"),
                (0 until vs.length()).map { j ->
                    vs.getJSONObject(j).let { ConflictModel.Version(it.getInt("number"), it.getString("text"), it.getString("origin"), it.getString("at"),
                        if (it.isNull("about")) "" else it.getString("about")) }
                })
        }
    }

    // Engine.kept: how many kept answers are new, and the words of each kept
    // entry that is not an answer.
    fun kept(json: String): Triple<Int, List<String>, List<Pair<String, String>>> {
        val o = JSONObject(json)
        val words = o.getJSONArray("words")
        val notes = o.getJSONArray("notes")
        return Triple(o.getInt("answers"), (0 until words.length()).map { words.getString(it) },
            (0 until notes.length()).map { i -> notes.getJSONObject(i).let { it.getString("title") to it.getString("page") } })
    }

    // Engine.conflictCounts (P4): lines owed an answer, by note id.
    fun conflictCounts(json: String): Map<Long, Int> {
        val arr = JSONArray(json)
        return (0 until arr.length()).associate { i -> arr.getJSONObject(i).let { it.getLong("note") to it.getInt("count") } }
    }

    // Engine.lines (slice REMARKS): the note's lines, in order.
    fun lines(json: String): List<RemarkModel.Line> {
        val arr = JSONArray(json)
        return (0 until arr.length()).map { i -> arr.getJSONObject(i).let { RemarkModel.Line(it.getString("sid"), it.getString("text")) } }
    }

    // Engine.remarks (slice REMARKS): the note's remarks, in reading order.
    fun remarks(json: String): List<RemarkModel.Remark> {
        val arr = JSONArray(json)
        return (0 until arr.length()).map { i ->
            val o = arr.getJSONObject(i)
            RemarkModel.Remark(o.getString("id"), o.getString("line"), o.getString("author"), o.getBoolean("mine"),
                o.getBoolean("waiting"), o.getString("at"), o.getString("line_text"), o.getString("text"), o.getBoolean("retired"))
        }
    }
}
