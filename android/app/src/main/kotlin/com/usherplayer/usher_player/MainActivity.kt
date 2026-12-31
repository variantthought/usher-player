package com.usherplayer.usher_player

import android.app.KeyguardManager
import android.app.PictureInPictureParams
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.util.Rational
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val BROWSER_CHANNEL = "com.usherplayer/browser"
        private const val PIP_CHANNEL = "com.usherplayer/pip"
    }

    private var pipChannel: MethodChannel? = null
    private var autoPipEnabled: Boolean = false

    /** Usher itself opened something: a share sheet, a page in the browser. */
    private var openedByUsher: Boolean = false

    private fun isPipSupported(): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
    }

    private fun buildPipParams(width: Int = 16, height: Int = 9): PictureInPictureParams? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return null
        val safeW = if (width > 0) width else 16
        val safeH = if (height > 0) height else 9
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(Rational(safeW, safeH))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(autoPipEnabled)
        }
        return builder.build()
    }

    private fun syncAutoPipParams() {
        if (!isPipSupported()) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                buildPipParams()?.let { setPictureInPictureParams(it) }
            } catch (_: Exception) {
            }
        }
    }

    /**
     * Android 12 and up makes the small window by itself, but not on every phone
     * for every way out (a notification, the recent apps). Called when Usher
     * leaves the front, so Usher asks for it too. Not when the phone sleeps or
     * is locked, nor in split screen, where the video stays visible.
     */
    private fun enterPipOnLeaving() {
        if (!autoPipEnabled || openedByUsher || isFinishing || !isPipSupported()) return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        if (isInPictureInPictureMode || isInMultiWindowMode) return
        val power = getSystemService(Context.POWER_SERVICE) as? PowerManager
        val keyguard = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        if (power?.isInteractive == false || keyguard?.isKeyguardLocked == true) return
        enterPipMode(16, 9)
    }

    private fun enterPipMode(width: Int = 16, height: Int = 9): Boolean {
        if (!isPipSupported()) return false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        return try {
            val params = buildPipParams(width, height) ?: return false
            enterPictureInPictureMode(params)
        } catch (_: Exception) {
            false
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BROWSER_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "openUrl") {
                    val url = call.argument<String>("url")?.trim()
                    if (url.isNullOrEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        openedByUsher = true
                        startActivity(intent)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                } else if (call.method == "shareText") {
                    val text = call.argument<String>("text")?.trim()
                    if (text.isNullOrEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        val send = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            putExtra(Intent.EXTRA_TEXT, text)
                            putExtra(Intent.EXTRA_SUBJECT, call.argument<String>("subject"))
                        }
                        openedByUsher = true
                        startActivity(Intent.createChooser(send, null))
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                } else if (call.method == "setKeepScreenOn") {
                    if (call.argument<Boolean>("on") == true) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    result.success(true)
                } else if (call.method == "openAccessibilitySettings") {
                    try {
                        openedByUsher = true
                        startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                } else {
                    result.notImplemented()
                }
            }

        pipChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PIP_CHANNEL).also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "isPipSupported" -> result.success(isPipSupported())
                    "setAutoPipEnabled" -> {
                        autoPipEnabled = call.argument<Boolean>("enabled") ?: false
                        syncAutoPipParams()
                        result.success(true)
                    }
                    "enterPip" -> {
                        val width = call.argument<Int>("width") ?: 16
                        val height = call.argument<Int>("height") ?: 9
                        result.success(enterPipMode(width, height))
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onPause() {
        enterPipOnLeaving()
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        openedByUsher = false
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (autoPipEnabled &&
            !openedByUsher &&
            isPipSupported() &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            Build.VERSION.SDK_INT < Build.VERSION_CODES.S &&
            !isInPictureInPictureMode
        ) {
            enterPipMode(16, 9)
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        pipChannel?.invokeMethod("onPipModeChanged", isInPictureInPictureMode)
    }
}
