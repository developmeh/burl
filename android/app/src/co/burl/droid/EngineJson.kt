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
                (0 until cs.length()).map { j -> choice(cs.getJSONObject(j)) })
        }
    }

    private fun choice(c: JSONObject) = AnswerModel.Choice(
        c.getString("text"), c.getBoolean("checked"), c.getBoolean("field"),
        if (c.isNull("label")) null else c.getString("label"))
}
