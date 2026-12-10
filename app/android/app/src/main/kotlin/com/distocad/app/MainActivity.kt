package com.distocad.app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var leicaPlugin: LeicaDistoPlugin? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        leicaPlugin = LeicaDistoPlugin(this).also {
            it.registerWith(flutterEngine)
        }
    }
}
