package com.fourbmobiles.app

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var shortcutChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BluetoothPrinterPlugin.CHANNEL)
            .setMethodCallHandler(BluetoothPrinterPlugin(this))

        // App shortcuts (long-press the app icon): Flutter asks once at
        // startup for a route that launched the app, and gets pushed
        // "onShortcut" if the app was already running.
        shortcutChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHORTCUT_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "getInitialRoute") {
                    result.success(takeRouteFrom(intent))
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val route = takeRouteFrom(intent) ?: return
        shortcutChannel?.invokeMethod("onShortcut", route)
    }

    private fun takeRouteFrom(intent: Intent?): String? {
        if (intent == null) return null
        val route = intent.getStringExtra(EXTRA_ROUTE) ?: return null
        // Consume it so a later configuration change doesn't re-open the same screen.
        intent.removeExtra(EXTRA_ROUTE)
        return route
    }

    companion object {
        const val SHORTCUT_CHANNEL = "com.fourbmobiles.app/shortcuts"
        const val EXTRA_ROUTE = "route"
    }
}
