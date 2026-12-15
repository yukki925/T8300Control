package com.amin.t8300control

import android.app.Activity
import android.app.AlertDialog
import android.content.pm.PackageManager
import android.graphics.Color
import android.os.Bundle
import android.view.Gravity
import android.view.Menu
import android.view.MenuItem
import android.view.View
import android.view.ViewGroup
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import rikka.shizuku.Shizuku

class MainActivity : Activity() {

    private val permRequest = 1001
    private val pageUrl = "file:///android_asset/webroot/index.html"
    private var pageLoaded = false

    private lateinit var web: WebView
    private lateinit var overlay: LinearLayout
    private lateinit var msg: TextView
    private lateinit var btn: Button

    private val onChange = Runnable { runOnUiThread { sync() } }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        buildUi()
        Svc.addListener(onChange)
    }

    override fun onResume() {
        super.onResume()
        Svc.bindIfReady()
        sync()
    }

    override fun onDestroy() {
        Svc.removeListener(onChange)
        web.removeJavascriptInterface("ksu")
        web.destroy()
        super.onDestroy()
    }

    private fun sync() {
        if (Svc.service != null) {
            overlay.visibility = View.GONE
            if (!pageLoaded) {
                web.loadUrl(pageUrl)
                pageLoaded = true
            }
            return
        }
        overlay.visibility = View.VISIBLE
        var text = "Menghubungkan ke Shizuku..."
        var action = "Cek lagi"
        try {
            when {
                !Shizuku.pingBinder() -> {
                    text = "Shizuku/AxManager belum berjalan. Jalankan dulu, lalu kembali ke sini."
                }
                Shizuku.isPreV11() -> {
                    text = "Versi Shizuku terlalu lama (pra-v11)."
                }
                Shizuku.checkSelfPermission() != PackageManager.PERMISSION_GRANTED -> {
                    text = "Aplikasi butuh izin Shizuku."
                    action = "Beri izin"
                }
            }
        } catch (t: Throwable) {
            text = "Shizuku belum siap."
        }
        msg.text = text
        btn.text = action
    }

    private fun onAction() {
        try {
            if (Shizuku.pingBinder() && !Shizuku.isPreV11() &&
                Shizuku.checkSelfPermission() != PackageManager.PERMISSION_GRANTED
            ) {
                if (Shizuku.shouldShowRequestPermissionRationale()) {
                    msg.text = "Izin ditolak permanen. Aktifkan lewat aplikasi Shizuku/AxManager."
                } else {
                    Shizuku.requestPermission(permRequest)
                }
                return
            }
        } catch (t: Throwable) {
        }
        Svc.bindIfReady()
        sync()
    }

    private fun buildUi() {
        val dp = resources.displayMetrics.density
        val pad = (24 * dp).toInt()
        val bg = Color.parseColor("#0b0f17")

        val root = FrameLayout(this)
        root.setBackgroundColor(bg)

        web = WebView(this)
        web.setBackgroundColor(bg)
        web.settings.javaScriptEnabled = true
        web.settings.domStorageEnabled = true
        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                !request.url.toString().startsWith("file:///android_asset/")
        }
        web.addJavascriptInterface(JsBridge(web), "ksu")
        root.addView(web, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)

        overlay = LinearLayout(this)
        overlay.orientation = LinearLayout.VERTICAL
        overlay.gravity = Gravity.CENTER
        overlay.setBackgroundColor(bg)
        overlay.setPadding(pad, pad, pad, pad)
        overlay.isClickable = true
        msg = TextView(this)
        msg.setTextColor(Color.parseColor("#e2e8f0"))
        msg.textSize = 16f
        msg.gravity = Gravity.CENTER
        btn = Button(this)
        btn.setOnClickListener { onAction() }
        overlay.addView(msg)
        overlay.addView(btn)
        root.addView(overlay, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)

        setContentView(root)
    }

    override fun onCreateOptionsMenu(menu: Menu): Boolean {
        menu.add(0, 1, 0, "Muat ulang")
        menu.add(0, 2, 1, "Pulihkan & reset modul")
        return true
    }

    override fun onOptionsItemSelected(item: MenuItem): Boolean {
        when (item.itemId) {
            1 -> web.reload()
            2 -> AlertDialog.Builder(this)
                .setMessage("Hentikan daemon, pulihkan semua setelan asli, dan hapus data modul?")
                .setPositiveButton("Lanjut") { _, _ -> resetModule() }
                .setNegativeButton("Batal", null)
                .show()
        }
        return true
    }

    private fun resetModule() {
        val s = Svc.service
        if (s == null) {
            Toast.makeText(this, "Shizuku belum terhubung", Toast.LENGTH_SHORT).show()
            return
        }
        Toast.makeText(this, "Memulihkan...", Toast.LENGTH_SHORT).show()
        Thread {
            try {
                s.exec("sh ${Svc.STATE}/uninstall.sh; echo done")
                Svc.install()
            } catch (t: Throwable) {
            }
            runOnUiThread {
                web.reload()
                Toast.makeText(this, "Modul direset", Toast.LENGTH_SHORT).show()
            }
        }.start()
    }
}
