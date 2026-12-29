package io.github.sudharamachandranrajeev.omadsp.mobile

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.AtomicFile
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

internal object Storage {
    private const val MAX_BYTES = 256 * 1024
    private val io = Executors.newSingleThreadExecutor()
    private val ui = Handler(Looper.getMainLooper())
    private var current: Curve? = null

    private fun prefs(context: Context) =
        context.getSharedPreferences("omadsp.eq.v1", Context.MODE_PRIVATE)

    fun readCurve(context: Context): Curve {
        current?.let { return it }
        val p = prefs(context)
        return try {
            val gains = p.getString("gains", null)?.split(",")?.map { it.toDouble() }
            Curve(p.getBoolean("enabled", true), gains ?: List(10) { 0.0 })
        } catch (_: RuntimeException) {
            Listening.problem = "The previous EQ settings could not be read. EQ is bypassed."
            Curve(enabled = false)
        }.also { current = it }
    }

    fun apply(context: Context, curve: Curve, result: MethodChannel.Result) {
        io.execute {
            val saved = try {
                prefs(context).edit().putBoolean("enabled", curve.enabled)
                    .putString("gains", curve.gains.joinToString(",")).commit()
            } catch (_: RuntimeException) {
                false
            }
            ui.post {
                if (!saved) {
                    result.error("storage", "EQ settings could not be saved.", null)
                } else {
                    current = curve
                    Listening.service?.rack?.update(curve)
                    result.success(Listening.status(context))
                }
            }
        }
    }

    fun library(context: Context, value: String?, result: MethodChannel.Result) {
        io.execute {
            try {
                val file = AtomicFile(File(context.noBackupFilesDir, "omadsp-library-v1.json"))
                if (value != null) {
                    val bytes = value.toByteArray(Charsets.UTF_8)
                    require(bytes.size in 1..MAX_BYTES)
                    val out = file.startWrite()
                    try {
                        out.write(bytes)
                        file.finishWrite(out)
                    } catch (e: Exception) {
                        file.failWrite(out)
                        throw e
                    }
                    if (!file.readFully().contentEquals(bytes)) throw IOException()
                    ui.post { result.success(null) }
                } else {
                    val base = file.baseFile
                    val json = if (base.exists() || File(base.path + ".bak").exists()) {
                        val bytes = file.readFully()
                        require(bytes.size in 1..MAX_BYTES)
                        bytes.toString(Charsets.UTF_8)
                    } else null
                    ui.post { result.success(json) }
                }
            } catch (_: Exception) {
                ui.post {
                    result.error("storage", "Check free space and the 256 KiB library limit.", null)
                }
            }
        }
    }
}

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "omadsp/session")
            .setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "load" -> return Storage.library(applicationContext, null, result)
                "save" -> return Storage.library(
                    applicationContext, requireNotNull(call.argument<String>("json")), result
                )
                "start" -> {
                    Listening.start(this)
                    if (Build.VERSION.SDK_INT >= 33 && Listening.requested &&
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                        PackageManager.PERMISSION_GRANTED) {
                        val prefs = getSharedPreferences("omadsp.consents", MODE_PRIVATE)
                        if (!prefs.getBoolean("asked", false)) {
                            prefs.edit().putBoolean("asked", true).apply()
                            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 17)
                        }
                    }
                }
                "stop" -> Listening.stop(this)
                "apply" -> {
                    val gains = requireNotNull(call.argument<List<*>>("gains"))
                    require(gains.size == 10)
                    val next = Curve(
                        requireNotNull(call.argument<Boolean>("enabled")),
                        gains.map { (it as Number).toDouble() }
                    )
                    return Storage.apply(applicationContext, next, result)
                }
                "status" -> Unit
                else -> return result.notImplemented()
            }
            result.success(Listening.status(this))
        } catch (_: RuntimeException) {
            result.error("session", "Invalid settings or unavailable Android service.", null)
        }
    }
}
