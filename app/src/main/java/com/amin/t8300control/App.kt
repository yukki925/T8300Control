package com.amin.t8300control

import android.app.Application

class App : Application() {
    override fun onCreate() {
        super.onCreate()
        Svc.init(this)
    }
}
