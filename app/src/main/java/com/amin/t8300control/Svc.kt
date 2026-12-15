package com.amin.t8300control

import android.content.ComponentName
import android.content.Context
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.IBinder
import android.provider.Settings
import android.util.Log
import rikka.shizuku.Shizuku
import java.util.concurrent.CopyOnWriteArraySet

// Holds the Shizuku UserService connection for the whole app process.
object Svc {
    const val STATE = "/data/local/tmp/t8300_suite_ax"
    private const val TAG = "T8300"

    @Volatile
    var service: IUserService? = null
        private set

    private var bound = false
    private lateinit var app: Context
    private val listeners = CopyOnWriteArraySet<Runnable>()

    private val args: Shizuku.UserServiceArgs by lazy {
        @Suppress("DEPRECATION")
        val ver = app.packageManager.getPackageInfo(app.packageName, 0).versionCode
        Shizuku.UserServiceArgs(ComponentName(app.packageName, UserService::class.java.name))
            .daemon(false)
            .processNameSuffix("svc")
            .debuggable(false)
            .version(ver)
    }

    private val conn = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            service = IUserService.Stub.asInterface(binder)
            notifyChange()
            Thread { afterConnect() }.start()
        }

        override fun onServiceDisconnected(name: ComponentName) {
            service = null
            synchronized(Svc) { bound = false }
            notifyChange()
        }
    }

    fun init(ctx: Context) {
        app = ctx.applicationContext
        Shizuku.addBinderReceivedListenerSticky {
            bindIfReady()
            notifyChange()
        }
        Shizuku.addBinderDeadListener {
            service = null
            synchronized(Svc) { bound = false }
            notifyChange()
        }
        Shizuku.addRequestPermissionResultListener { _, result ->
            if (result == PackageManager.PERMISSION_GRANTED) bindIfReady()
            notifyChange()
        }
    }

    fun addListener(r: Runnable) { listeners.add(r) }
    fun removeListener(r: Runnable) { listeners.remove(r) }
    private fun notifyChange() { listeners.forEach { it.run() } }

    fun bindIfReady() {
        try {
            if (!Shizuku.pingBinder() || Shizuku.isPreV11()) return
            if (Shizuku.checkSelfPermission() != PackageManager.PERMISSION_GRANTED) return
            synchronized(Svc) {
                if (bound) return
                bound = true
            }
            Shizuku.bindUserService(args, conn)
        } catch (t: Throwable) {
            synchronized(Svc) { bound = false }
            Log.w(TAG, "bind failed: $t")
        }
    }

    private fun asset(name: String): String =
        app.assets.open(name).bufferedReader().use { it.readText() }

    fun install(): String {
        val s = service ?: return "NOSERVICE"
        return s.install(asset("daemon.sh"), asset("config.conf"), asset("service.sh"), asset("uninstall.sh"))
    }

    // Starts boot.sh (a copy of the module's service.sh) detached from this process.
    private fun detached(script: String) =
        "( command -v setsid >/dev/null 2>&1 && setsid nohup sh $script || nohup sh $script ) >/dev/null 2>&1 </dev/null &"

    private fun afterConnect() {
        try {
            val s = service ?: return
            val r = install()
            val prefs = app.getSharedPreferences("t8300", Context.MODE_PRIVATE)
            val bootCount = Settings.Global.getInt(app.contentResolver, Settings.Global.BOOT_COUNT, -1)
            val firstRun = !prefs.contains("boot")
            val newBoot = bootCount != -1 && prefs.getInt("boot", -2) != bootCount
            if (bootCount != -1) prefs.edit().putInt("boot", bootCount).apply()
            if (newBoot && !firstRun) {
                // Same job as the module's service.sh: re-apply and start the daemon after a reboot.
                s.exec(detached("$STATE/boot.sh"))
            } else if (r == "UPDATED") {
                s.exec("[ -f $STATE/suite_active ] && sh $STATE/daemon.sh restart >/dev/null 2>&1; true")
            }
        } catch (t: Throwable) {
            Log.w(TAG, "afterConnect failed: $t")
        }
    }
}
