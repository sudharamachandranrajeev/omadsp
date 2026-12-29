package io.github.sudharamachandranrajeev.omadsp.mobile

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.media.audiofx.AudioEffect
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/** All app, tile, receiver and effect callbacks run in the same process on the main looper. */
internal object Listening {
    val cycle = ListeningCycle<SessionService> { it.retire() }
    val service get() = cycle.owner
    val requested get() = cycle.requested
    var problem: String? = null
    var refreshTile: (() -> Unit)? = null

    fun start(context: Context) {
        val generation = cycle.begin() ?: return
        problem = null
        try {
            val start = Intent(context, SessionService::class.java).setAction(generation)
            check(context.startForegroundService(start) != null)
        } catch (_: RuntimeException) {
            failed(generation)
        }
    }

    fun failed(generation: String?) {
        if (!cycle.retire(generation)) return
        problem = "Android blocked background listening. Try starting it with OmaDSP open."
        refreshTile?.invoke()
    }

    fun stop(context: Context, generation: String? = cycle.token) {
        if (!cycle.retire(generation)) return
        problem = null
        context.stopService(Intent(context, SessionService::class.java))
        refreshTile?.invoke()
    }

    fun status(context: Context): Map<String, Any?> {
        val rack = service?.rack
        val curve = Storage.readCurve(context)
        return mapOf(
            "running" to (service != null && requested),
            "starting" to cycle.starting,
            "enabled" to curve.enabled,
            "gains" to curve.gains,
            "sessions" to (rack?.sessions ?: 0),
            "active" to (rack?.active ?: 0),
            "error" to (problem ?: rack?.error)
        )
    }
}

class SessionService : Service() {
    private val channel = "omadsp.player_sessions.v1"
    private val stopAction = "io.github.sudharamachandranrajeev.omadsp.mobile.STOP"
    private var generation: String? = null
    private var registered = false
    private var summary: String? = null
    internal val rack: SessionRack = SessionRack(
        create = { id -> PlayerEffect(id) { handle -> onLost(id, handle) } },
        changed = ::updateNotice
    )

    private fun onLost(id: Int, effect: SessionEffect) = rack.lost(id, effect)

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (!registered || Listening.service !== this@SessionService) return
            // Third-party announcements are untrusted. Never use them for settings or service commands.
            // MODIFY_AUDIO_SETTINGS is normal permission. Anonymous broadcasts can still spoof IDs.
            val action = intent.action
            if (action != AudioEffect.ACTION_OPEN_AUDIO_EFFECT_CONTROL_SESSION &&
                action != AudioEffect.ACTION_CLOSE_AUDIO_EFFECT_CONTROL_SESSION) return
            val owner: String
            val id: Int
            try {
                owner = intent.getStringExtra(AudioEffect.EXTRA_PACKAGE_NAME) ?: return
                id = intent.getIntExtra(AudioEffect.EXTRA_AUDIO_SESSION, -1)
                if (Build.VERSION.SDK_INT >= 34) {
                    val sender = sentFromPackage
                    if (sender != null && sender != owner) return
                }
            } catch (_: RuntimeException) {
                return
            }
            if (action == AudioEffect.ACTION_OPEN_AUDIO_EFFECT_CONTROL_SESSION) rack.open(id, owner)
            else rack.close(id, owner)
        }
    }

    private fun description(): String = when {
        !Storage.readCurve(this).enabled -> "EQ bypassed · listening for compatible players"
        rack.active > 0 -> "EQ active on ${rack.active} player session(s)"
        rack.sessions > 0 -> "Player announced a session but EQ control is unavailable"
        else -> "Waiting for a compatible player"
    }

    private fun notice(text: String): Notification {
        val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        val open = PendingIntent.getActivity(this, 1, Intent(this, MainActivity::class.java), flags)
        val stop = PendingIntent.getService(
            // Distinct actions prevent FLAG_UPDATE_CURRENT retargeting an old notification.
            this, 2, Intent(this, SessionService::class.java).setAction(stopAction + generation), flags
        )
        return Notification.Builder(this, channel)
            .setSmallIcon(R.drawable.ic_omadsp)
            .setContentTitle("OmaDSP")
            .setContentText(text)
            .setContentIntent(open)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, "Stop", stop).build())
            .build()
    }

    private fun updateNotice() {
        if (!registered) return
        val text = description()
        if (summary == text) return
        try {
            requireNotNull(getSystemService(NotificationManager::class.java)).notify(1, notice(text))
            summary = text
        } catch (_: RuntimeException) {
            Listening.problem = "Notification update failed. You can stop listening here."
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action
        if (action != null && action.startsWith(stopAction)) {
            Listening.stop(this, action.removePrefix(stopAction))
            if (!Listening.requested) stopSelfResult(startId)
            return START_NOT_STICKY
        }
        if (!Listening.cycle.attach(action, this)) {
            if (!Listening.requested) stopSelfResult(startId)
            return START_NOT_STICKY
        }
        generation = action
        try {
            val manager = requireNotNull(getSystemService(NotificationManager::class.java))
            manager.createNotificationChannel(
                NotificationChannel(channel, "Player sessions", NotificationManager.IMPORTANCE_LOW)
            )
            val notification = notice(description())
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(1, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else startForeground(1, notification)
            val filter = IntentFilter().apply {
                addAction(AudioEffect.ACTION_OPEN_AUDIO_EFFECT_CONTROL_SESSION)
                addAction(AudioEffect.ACTION_CLOSE_AUDIO_EFFECT_CONTROL_SESSION)
            }
            val permission = Manifest.permission.MODIFY_AUDIO_SETTINGS
            if (Build.VERSION.SDK_INT >= 33) {
                registerReceiver(receiver, filter, permission, null, Context.RECEIVER_EXPORTED)
            } else registerReceiver(receiver, filter, permission, null)
            registered = true
            rack.update(Storage.readCurve(this))
            Listening.refreshTile?.invoke()
        } catch (_: RuntimeException) {
            Listening.failed(generation)
            stopSelfResult(startId)
        }
        return START_NOT_STICKY
    }

    internal fun retire() {
        if (registered) {
            registered = false
            unregisterReceiver(receiver)
        }
        rack.clear()
        summary = null
        stopForeground(STOP_FOREGROUND_REMOVE)
    }

    override fun onDestroy() {
        Listening.cycle.destroyed(generation, this)
        Listening.refreshTile?.invoke()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?) = null
}

class SessionTile : TileService() {
    private fun refresh() {
        val tile = qsTile ?: return
        val on = Listening.requested && Listening.service != null
        tile.state = if (on) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.label = "OmaDSP"
        if (Build.VERSION.SDK_INT >= 29) {
            tile.subtitle = when {
                Listening.problem != null -> "Check app"
                on -> "Listening"
                Listening.requested -> "Starting"
                else -> "Stopped"
            }
        }
        tile.updateTile()
    }

    override fun onStartListening() {
        super.onStartListening()
        Listening.refreshTile = ::refresh
        refresh()
    }

    override fun onStopListening() {
        Listening.refreshTile = null
        super.onStopListening()
    }

    override fun onClick() {
        super.onClick()
        if (isLocked) unlockAndRun { toggle() } else toggle()
    }

    private fun toggle() {
        if (Listening.requested) Listening.stop(this) else Listening.start(this)
        refresh()
    }
}
