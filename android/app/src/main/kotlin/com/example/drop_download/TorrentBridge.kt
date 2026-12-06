package com.example.drop_download

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import com.frostwire.jlibtorrent.Priority
import com.frostwire.jlibtorrent.SessionManager
import com.frostwire.jlibtorrent.SettingsPack
import com.frostwire.jlibtorrent.Sha1Hash
import com.frostwire.jlibtorrent.TorrentHandle
import com.frostwire.jlibtorrent.TorrentInfo
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/**
 * جسر التورنت: يربط Flutter بمكتبة libtorrent (عبر jlibtorrent).
 * القناة: com.dropdownload/torrent
 */
class TorrentBridge(private val activity: Activity, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {

    companion object {
        const val PICK_REQUEST = 7311
        private val PUBLIC_TRACKERS = listOf(
            "udp://tracker.opentrackr.org:1337/announce",
            "udp://open.tracker.cl:1337/announce",
            "udp://tracker.torrent.eu.org:451/announce",
            "udp://exodus.desync.com:6969/announce",
            "udp://open.stealth.si:80/announce",
            "udp://tracker.openbittorrent.com:6969/announce",
            "udp://explodie.org:6969/announce",
            "udp://tracker.dler.org:6969/announce"
        )
    }

    private class Pending(val info: TorrentInfo, val rawBytes: ByteArray?, val sourcePath: String?)

    private class Entry(
        val hash: String,
        val sha1: Sha1Hash,
        var name: String,
        val savePath: String,
        val totalSize: Long,
        val isPrivate: Boolean,
        val fileCount: Int,
        val selected: List<Int>
    ) {
        var paused: Boolean = false
        var pauseApplied: Boolean = false
        var completed: Boolean = false
        var trackersAdded: Boolean = false
        var prioApplied: Boolean = false
        var autoOff: Boolean = false
    }

    private val io = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var session: SessionManager? = null
    private val entries = LinkedHashMap<String, Entry>()
    private val pending = HashMap<String, Pending>()
    private var pickResult: MethodChannel.Result? = null

    init {
        MethodChannel(messenger, "com.dropdownload/torrent").setMethodCallHandler(this)
    }

    // ------------------------------------------------------------------
    // أدوات مساعدة
    // ------------------------------------------------------------------
    private fun storeDir(): File {
        val d = File(activity.filesDir, "torrents")
        d.mkdirs()
        return d
    }

    private fun recordsFile(): File = File(activity.filesDir, "torrents.json")

    private fun trySetInt(sp: SettingsPack, name: String, value: Int) {
        try {
            for (m in sp.javaClass.methods) {
                if (m.name == name && m.parameterTypes.size == 1 && m.parameterTypes[0] == Int::class.javaPrimitiveType) {
                    m.invoke(sp, value)
                    return
                }
            }
        } catch (e: Throwable) {
        }
    }

    private fun boolCall(target: Any, name: String): Boolean {
        return try {
            target.javaClass.getMethod(name).invoke(target) as Boolean
        } catch (e: Throwable) {
            false
        }
    }

    private fun setAutoManaged(th: TorrentHandle, on: Boolean) {
        try {
            val flag = Class.forName("com.frostwire.jlibtorrent.TorrentFlags").getField("AUTO_MANAGED").get(null)
            val methodName = if (on) "setFlags" else "unsetFlags"
            for (m in th.javaClass.methods) {
                if (m.name == methodName && m.parameterTypes.size == 1) {
                    m.invoke(th, flag)
                    return
                }
            }
        } catch (e: Throwable) {
        }
    }

    private fun addTrackerSafe(th: TorrentHandle, url: String) {
        try {
            val cls = Class.forName("com.frostwire.jlibtorrent.AnnounceEntry")
            val announce = cls.getConstructor(String::class.java).newInstance(url)
            for (m in th.javaClass.methods) {
                if (m.name == "addTracker" && m.parameterTypes.size == 1) {
                    m.invoke(th, announce)
                    return
                }
            }
        } catch (e: Throwable) {
        }
    }

    private fun fetchMagnetBytes(s: SessionManager, uri: String, timeoutSec: Int, dir: File): ByteArray? {
        val methods = s.javaClass.methods.filter { it.name == "fetchMagnet" }
        try {
            for (m in methods) {
                val pt = m.parameterTypes
                if (pt.size == 3 && pt[2] == File::class.java) {
                    return m.invoke(s, uri, timeoutSec, dir) as? ByteArray
                }
            }
            for (m in methods) {
                if (m.parameterTypes.size == 2) {
                    return m.invoke(s, uri, timeoutSec) as? ByteArray
                }
            }
        } catch (e: java.lang.reflect.InvocationTargetException) {
            throw (e.targetException ?: e)
        }
        throw RuntimeException("fetchMagnet unavailable")
    }

    private fun downloadWithPriorities(s: SessionManager, ti: TorrentInfo, dir: File, prios: Array<Priority>) {
        var m5: java.lang.reflect.Method? = null
        var m6: java.lang.reflect.Method? = null
        for (m in s.javaClass.methods) {
            if (m.name != "download") continue
            val pt = m.parameterTypes
            if (pt.isNotEmpty() && pt[0] == TorrentInfo::class.java) {
                if (pt.size == 5) m5 = m
                if (pt.size == 6) m6 = m
            }
        }
        try {
            if (m5 != null) {
                m5.invoke(s, ti, dir, null, prios, null)
            } else if (m6 != null) {
                m6.invoke(s, ti, dir, null, prios, null, null)
            } else {
                s.download(ti, dir)
            }
        } catch (e: java.lang.reflect.InvocationTargetException) {
            throw (e.targetException ?: e)
        }
    }

    private fun runAsync(result: MethodChannel.Result, block: () -> Any?) {
        io.execute {
            try {
                val r = block()
                mainHandler.post { result.success(r) }
            } catch (e: Throwable) {
                val msg = e.message ?: e.toString()
                mainHandler.post { result.error("torrent_error", msg, null) }
            }
        }
    }

    // ------------------------------------------------------------------
    // الجلسة
    // ------------------------------------------------------------------
    @Synchronized
    private fun ensureSession(): SessionManager {
        val existing = session
        if (existing != null) return existing
        val s = SessionManager()
        s.start()
        try {
            val sp = SettingsPack()
            trySetInt(sp, "connectionsLimit", 600)
            trySetInt(sp, "activeDownloads", -1)
            trySetInt(sp, "activeSeeds", -1)
            trySetInt(sp, "activeLimit", -1)
            s.applySettings(sp)
        } catch (e: Throwable) {
        }
        session = s
        restoreSaved(s)
        return s
    }

    private fun buildEntry(ti: TorrentInfo, savePath: String, selected: List<Int>): Entry {
        val sha1 = ti.infoHashV1()
        return Entry(
            sha1.toString(),
            sha1,
            ti.name(),
            savePath,
            ti.totalSize(),
            boolCall(ti, "isPrivate"),
            ti.numFiles(),
            selected
        )
    }

    private fun prioritiesFor(count: Int, selected: List<Int>): Array<Priority> {
        return Array(count) { i -> if (selected.contains(i)) Priority.NORMAL else Priority.IGNORE }
    }

    private fun addToSession(s: SessionManager, ti: TorrentInfo, entry: Entry) {
        val dir = File(entry.savePath)
        dir.mkdirs()
        downloadWithPriorities(s, ti, dir, prioritiesFor(entry.fileCount, entry.selected))
    }

    private fun restoreSaved(s: SessionManager) {
        try {
            val f = recordsFile()
            if (!f.exists()) return
            val arr = JSONArray(f.readText())
            for (i in 0 until arr.length()) {
                try {
                    val o = arr.getJSONObject(i)
                    val hash = o.getString("hash")
                    val tf = File(storeDir(), "$hash.torrent")
                    if (!tf.exists()) continue
                    val ti = TorrentInfo(tf)
                    val sel = ArrayList<Int>()
                    val sa = o.optJSONArray("selected")
                    if (sa != null) {
                        for (j in 0 until sa.length()) sel.add(sa.getInt(j))
                    }
                    val entry = buildEntry(ti, o.getString("savePath"), sel)
                    entry.paused = o.optBoolean("paused", false)
                    entry.completed = o.optBoolean("completed", false)
                    if (entry.completed) {
                        entry.paused = true
                    } else {
                        addToSession(s, ti, entry)
                    }
                    synchronized(entries) { entries[entry.hash] = entry }
                } catch (e: Throwable) {
                }
            }
        } catch (e: Throwable) {
        }
    }

    private fun saveRecords() {
        try {
            val arr = JSONArray()
            val snapshot = synchronized(entries) { entries.values.toList() }
            for (e in snapshot) {
                val o = JSONObject()
                o.put("hash", e.hash)
                o.put("name", e.name)
                o.put("savePath", e.savePath)
                o.put("paused", e.paused)
                o.put("completed", e.completed)
                val sa = JSONArray()
                for (i in e.selected) sa.put(i)
                o.put("selected", sa)
                arr.put(o)
            }
            recordsFile().writeText(arr.toString())
        } catch (ex: Throwable) {
        }
    }

    // ------------------------------------------------------------------
    // الفحص والبدء
    // ------------------------------------------------------------------
    private fun inspect(source: String): Map<String, Any?> {
        val s = ensureSession()
        var raw: ByteArray? = null
        var srcPath: String? = null
        val ti: TorrentInfo
        if (source.startsWith("magnet:")) {
            val dir = File(activity.cacheDir, "magnet")
            dir.mkdirs()
            val data = fetchMagnetBytes(s, source, 90, dir) ?: throw RuntimeException("meta_timeout")
            raw = data
            ti = TorrentInfo.bdecode(data)
        } else {
            srcPath = source
            ti = TorrentInfo(File(source))
        }
        val token = UUID.randomUUID().toString()
        synchronized(pending) { pending[token] = Pending(ti, raw, srcPath) }

        val fs = ti.files()
        val files = ArrayList<Map<String, Any?>>()
        for (i in 0 until ti.numFiles()) {
            files.add(mapOf("index" to i, "path" to fs.filePath(i), "size" to fs.fileSize(i)))
        }
        return mapOf(
            "token" to token,
            "name" to ti.name(),
            "totalSize" to ti.totalSize(),
            "isPrivate" to boolCall(ti, "isPrivate"),
            "hash" to ti.infoHashV1().toString(),
            "files" to files
        )
    }

    private fun startTorrent(token: String, selected: List<Int>, savePath: String): String {
        val s = ensureSession()
        val p = synchronized(pending) { pending.remove(token) } ?: throw RuntimeException("expired")
        val ti = p.info
        val count = ti.numFiles()
        val sel: List<Int> = if (selected.isEmpty()) (0 until count).toList() else selected
        val entry = buildEntry(ti, savePath, sel)

        val exists = synchronized(entries) { entries.containsKey(entry.hash) }
        if (exists) return entry.hash

        // نسخة من ملف .torrent لاستئناف التحميل بعد إعادة تشغيل التطبيق
        val saved = File(storeDir(), "${entry.hash}.torrent")
        val raw = p.rawBytes
        val src = p.sourcePath
        if (raw != null) {
            saved.writeBytes(raw)
        } else if (src != null) {
            File(src).copyTo(saved, true)
        }

        addToSession(s, ti, entry)
        synchronized(entries) { entries[entry.hash] = entry }
        saveRecords()
        return entry.hash
    }

    // ------------------------------------------------------------------
    // الحالة
    // ------------------------------------------------------------------
    private fun applyNow(th: TorrentHandle, e: Entry) {
        if (!e.autoOff) {
            e.autoOff = true
            setAutoManaged(th, false)
        }
        if (!e.prioApplied) {
            e.prioApplied = true
            try {
                th.prioritizeFiles(prioritiesFor(e.fileCount, e.selected))
            } catch (x: Throwable) {
            }
        }
        if (!e.trackersAdded) {
            e.trackersAdded = true
            if (!e.isPrivate) {
                for (t in PUBLIC_TRACKERS) addTrackerSafe(th, t)
            }
        }
        if (e.paused != e.pauseApplied) {
            e.pauseApplied = e.paused
            try {
                if (e.paused) th.pause() else th.resume()
            } catch (x: Throwable) {
            }
        }
    }

    private fun listAll(): List<Map<String, Any?>> {
        val s = session
        val out = ArrayList<Map<String, Any?>>()
        val snapshot = synchronized(entries) { entries.values.toList() }
        var changed = false
        for (e in snapshot) {
            var state = "ADDING"
            var progress = 0.0
            var down = 0
            var up = 0
            var peers = 0
            var seeds = 0
            var wanted = e.totalSize
            var done = 0L
            if (e.completed) {
                state = "COMPLETED"
                progress = 1.0
                done = wanted
            } else if (s != null) {
                try {
                    val th = s.find(e.sha1)
                    if (th != null && th.isValid()) {
                        applyNow(th, e)
                        val st = th.status()
                        state = st.state().name
                        progress = st.progress().toDouble()
                        down = st.downloadRate()
                        up = st.uploadRate()
                        peers = st.numPeers()
                        seeds = st.numSeeds()
                        wanted = st.totalWanted()
                        done = st.totalWantedDone()
                        val finished = state == "FINISHED" || state == "SEEDING" || (wanted > 0 && done >= wanted)
                        if (finished) {
                            e.completed = true
                            e.paused = true
                            applyNow(th, e)
                            changed = true
                            state = "COMPLETED"
                            progress = 1.0
                            down = 0
                            up = 0
                        } else if (e.paused) {
                            state = "PAUSED"
                            down = 0
                            up = 0
                        }
                    }
                } catch (x: Throwable) {
                }
            }
            out.add(
                mapOf(
                    "hash" to e.hash,
                    "name" to e.name,
                    "savePath" to e.savePath,
                    "state" to state,
                    "progress" to progress,
                    "downloadRate" to down,
                    "uploadRate" to up,
                    "peers" to peers,
                    "seeds" to seeds,
                    "totalWanted" to wanted,
                    "totalDone" to done,
                    "totalSize" to e.totalSize,
                    "paused" to e.paused,
                    "completed" to e.completed,
                    "fileCount" to e.fileCount,
                    "selectedCount" to e.selected.size
                )
            )
        }
        if (changed) saveRecords()
        return out
    }

    private fun details(hash: String): List<Map<String, Any?>> {
        val e = synchronized(entries) { entries[hash] } ?: return emptyList()
        val ti = TorrentInfo(File(storeDir(), "$hash.torrent"))
        val fs = ti.files()
        val out = ArrayList<Map<String, Any?>>()
        for (i in 0 until ti.numFiles()) {
            out.add(
                mapOf(
                    "index" to i,
                    "path" to fs.filePath(i),
                    "size" to fs.fileSize(i),
                    "selected" to e.selected.contains(i)
                )
            )
        }
        return out
    }

    private fun setPaused(hash: String, paused: Boolean) {
        val e = synchronized(entries) { entries[hash] } ?: return
        if (e.completed) return
        e.paused = paused
        val s = session
        if (s != null) {
            try {
                val th = s.find(e.sha1)
                if (th != null && th.isValid()) applyNow(th, e)
            } catch (x: Throwable) {
            }
        }
        saveRecords()
    }

    private fun removeTorrent(hash: String, deleteFiles: Boolean) {
        val e = synchronized(entries) { entries.remove(hash) }
        val s = session
        if (e != null && s != null) {
            try {
                val th = s.find(e.sha1)
                if (th != null && th.isValid()) s.remove(th)
            } catch (x: Throwable) {
            }
        }
        val stored = File(storeDir(), "$hash.torrent")
        if (deleteFiles && e != null) {
            try {
                val ti = TorrentInfo(stored)
                val fs = ti.files()
                val base = File(e.savePath)
                for (i in e.selected) {
                    val f = File(base, fs.filePath(i))
                    if (f.exists()) f.delete()
                    var parent = f.parentFile
                    while (parent != null && parent.absolutePath != base.absolutePath && parent.isDirectory) {
                        val kids = parent.list()
                        if (kids == null || kids.isNotEmpty()) break
                        parent.delete()
                        parent = parent.parentFile
                    }
                }
                File(base, ".$hash.parts").delete()
            } catch (x: Throwable) {
            }
        }
        stored.delete()
        saveRecords()
    }

    // ------------------------------------------------------------------
    // اختيار ملف .torrent
    // ------------------------------------------------------------------
    private fun startPick(result: MethodChannel.Result) {
        pickResult?.success(null)
        pickResult = result
        val i = Intent(Intent.ACTION_OPEN_DOCUMENT)
        i.addCategory(Intent.CATEGORY_OPENABLE)
        i.type = "*/*"
        activity.startActivityForResult(i, PICK_REQUEST)
    }

    fun handleActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_REQUEST) return false
        val res = pickResult
        pickResult = null
        if (res == null) return true
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            res.success(null)
            return true
        }
        io.execute {
            try {
                val path = copyUriToCache(uri)
                mainHandler.post { res.success(path) }
            } catch (e: Throwable) {
                val msg = e.message ?: e.toString()
                mainHandler.post { res.error("pick_failed", msg, null) }
            }
        }
        return true
    }

    fun copyUriToCache(uri: Uri): String {
        val dir = File(activity.cacheDir, "picked")
        dir.mkdirs()
        val out = File(dir, "t_" + System.currentTimeMillis() + ".torrent")
        val input = activity.contentResolver.openInputStream(uri) ?: throw RuntimeException("cannot open file")
        input.use { ins ->
            out.outputStream().use { os -> ins.copyTo(os) }
        }
        return out.absolutePath
    }

    // ------------------------------------------------------------------
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "init" -> runAsync(result) { ensureSession(); true }
            "pickTorrent" -> startPick(result)
            "inspect" -> {
                val src = call.argument<String>("source") ?: ""
                runAsync(result) { inspect(src) }
            }
            "start" -> {
                val token = call.argument<String>("token") ?: ""
                val savePath = call.argument<String>("savePath") ?: ""
                val selected: List<Int> = call.argument<List<Int>>("selected") ?: emptyList()
                runAsync(result) { startTorrent(token, selected, savePath) }
            }
            "list" -> runAsync(result) { listAll() }
            "details" -> {
                val h = call.argument<String>("hash") ?: ""
                runAsync(result) { details(h) }
            }
            "pause" -> {
                val h = call.argument<String>("hash") ?: ""
                runAsync(result) { setPaused(h, true); true }
            }
            "resume" -> {
                val h = call.argument<String>("hash") ?: ""
                runAsync(result) { setPaused(h, false); true }
            }
            "remove" -> {
                val h = call.argument<String>("hash") ?: ""
                val del = call.argument<Boolean>("deleteFiles") ?: false
                runAsync(result) { removeTorrent(h, del); true }
            }
            else -> result.notImplemented()
        }
    }
}
