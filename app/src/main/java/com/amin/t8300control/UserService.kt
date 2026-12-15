package com.amin.t8300control

import org.json.JSONObject
import java.io.File
import kotlin.system.exitProcess

// Runs inside the Shizuku server process (shell uid 2000), like AxManager's exec.
class UserService : IUserService.Stub() {

    override fun destroy() {
        exitProcess(0)
    }

    override fun exec(command: String): String {
        return try {
            val p = ProcessBuilder("sh", "-c", command).start()
            p.outputStream.close()
            var err = ""
            val t = Thread { err = p.errorStream.bufferedReader().readText() }
            t.start()
            val out = p.inputStream.bufferedReader().readText()
            t.join()
            val code = p.waitFor()
            JSONObject().put("code", code).put("out", out).put("err", err).toString()
        } catch (e: Throwable) {
            JSONObject().put("code", -1).put("out", "").put("err", e.toString()).toString()
        }
    }

    override fun install(daemon: String, config: String, boot: String, uninstall: String): String {
        val dir = File("/data/local/tmp/t8300_suite_ax")
        dir.mkdirs()
        var daemonChanged = false

        fun put(name: String, text: String, overwrite: Boolean) {
            val f = File(dir, name)
            if (f.exists() && (!overwrite || f.readText() == text)) return
            val tmp = File(dir, "$name.new")
            tmp.writeText(text)
            tmp.setReadable(true, false)
            tmp.setExecutable(true, false)
            tmp.renameTo(f)
            if (name == "daemon.sh") daemonChanged = true
        }

        put("daemon.sh", daemon, true)
        put("boot.sh", boot, true)
        put("uninstall.sh", uninstall, true)
        put("config.conf", config, false)
        val games = File(dir, "games.list")
        if (!games.exists()) games.createNewFile()
        return if (daemonChanged) "UPDATED" else "SAME"
    }
}
