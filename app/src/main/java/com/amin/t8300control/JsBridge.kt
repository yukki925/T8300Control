package com.amin.t8300control

import android.webkit.JavascriptInterface
import android.webkit.WebView
import org.json.JSONObject
import java.util.concurrent.Executors

// Implements the same `ksu.exec(cmd, options, callbackName)` contract that webroot/app.js already uses
// with AxManager, so the WebUI runs unchanged.
class JsBridge(private val web: WebView) {
    private val pool = Executors.newCachedThreadPool()
    private val cbName = Regex("^[A-Za-z0-9_]+$")

    @JavascriptInterface
    fun exec(cmd: String, options: String, callback: String) {
        if (!cbName.matches(callback)) return
        pool.execute {
            var code = 1
            var out = ""
            var err = "Shizuku belum terhubung"
            val svc = Svc.service
            if (svc != null) {
                try {
                    val j = JSONObject(svc.exec(cmd))
                    code = j.getInt("code")
                    out = j.getString("out")
                    err = j.getString("err")
                } catch (t: Throwable) {
                    err = t.toString()
                }
            }
            val js = "window[" + JSONObject.quote(callback) + "](" + code + "," +
                JSONObject.quote(out) + "," + JSONObject.quote(err) + ")"
            web.post { web.evaluateJavascript(js, null) }
        }
    }
}
