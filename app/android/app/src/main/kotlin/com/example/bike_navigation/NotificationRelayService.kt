package com.example.bike_navigation

import android.app.Notification
import android.content.ComponentName
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/** Reads SMS/WhatsApp previews and the active Android media session in memory. */
class NotificationRelayService : NotificationListenerService() {
    private var mediaSessionManager: MediaSessionManager? = null
    private var mediaController: MediaController? = null

    private val mediaCallback = object : MediaController.Callback() {
        override fun onMetadataChanged(metadata: MediaMetadata?) = publishMediaState()
        override fun onPlaybackStateChanged(state: PlaybackState?) = publishMediaState()

        override fun onSessionDestroyed() {
            mediaController?.unregisterCallback(this)
            mediaController = null
            publishMediaState()
        }
    }

    private val sessionsListener = MediaSessionManager.OnActiveSessionsChangedListener { sessions ->
        val candidates = sessions.orEmpty().filter { it.packageName != packageName }
        val selected = candidates.firstOrNull {
            it.playbackState?.state == PlaybackState.STATE_PLAYING
        } ?: candidates.firstOrNull {
            !it.metadata?.getString(MediaMetadata.METADATA_KEY_TITLE).isNullOrBlank()
        } ?: candidates.firstOrNull()
        if (mediaController?.sessionToken != selected?.sessionToken) {
            mediaController?.unregisterCallback(mediaCallback)
            mediaController = selected
            mediaController?.registerCallback(mediaCallback)
        }
        publishMediaState()
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        instance = this
        try {
            val component = ComponentName(this, NotificationRelayService::class.java)
            mediaSessionManager = getSystemService(MediaSessionManager::class.java)
            mediaSessionManager?.addOnActiveSessionsChangedListener(sessionsListener, component)
            sessionsListener.onActiveSessionsChanged(mediaSessionManager?.getActiveSessions(component))
        } catch (_: SecurityException) {
            publishMediaState()
        }
    }

    override fun onListenerDisconnected() {
        mediaSessionManager?.removeOnActiveSessionsChangedListener(sessionsListener)
        mediaController?.unregisterCallback(mediaCallback)
        mediaController = null
        mediaSessionManager = null
        publishMediaState()
        instance = null
        super.onListenerDisconnected()
    }

    private fun currentMediaState(): Map<String, Any> {
        val controller = mediaController
        val metadata = controller?.metadata
        val title = metadata?.getString(MediaMetadata.METADATA_KEY_TITLE).orEmpty()
        val artist = (
            metadata?.getString(MediaMetadata.METADATA_KEY_ARTIST)
                ?: metadata?.getString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST)
                ?: metadata?.getString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE)
        ).orEmpty()
        val source = controller?.packageName?.let(::applicationLabel).orEmpty()
        val audio = getSystemService(AudioManager::class.java)
        val volume = if (audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC) == 0) 0 else
            audio.getStreamVolume(AudioManager.STREAM_MUSIC) * 100 /
                audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        return mapOf(
            "playing" to (controller?.playbackState?.state == PlaybackState.STATE_PLAYING),
            "volume" to volume,
            "title" to title,
            "artist" to artist,
            "source" to source,
        )
    }

    @Suppress("DEPRECATION")
    private fun applicationLabel(packageName: String): String = try {
        val app = packageManager.getApplicationInfo(packageName, 0)
        packageManager.getApplicationLabel(app).toString()
    } catch (_: Exception) {
        packageName.substringAfterLast('.')
    }

    private fun publishMediaState() {
        val state = currentMediaState()
        sendBroadcast(
            android.content.Intent(ACTION_MEDIA_CHANGED)
                .setPackage(packageName)
                .putExtra(EXTRA_MEDIA_PLAYING, state["playing"] as Boolean)
                .putExtra(EXTRA_MEDIA_VOLUME, state["volume"] as Int)
                .putExtra(EXTRA_MEDIA_TITLE, state["title"] as String)
                .putExtra(EXTRA_MEDIA_ARTIST, state["artist"] as String)
                .putExtra(EXTRA_MEDIA_SOURCE, state["source"] as String),
        )
    }

    private fun controlMedia(command: String): Boolean {
        if (command == "volumeDown" || command == "volumeUp") {
            val direction = if (command == "volumeDown") {
                AudioManager.ADJUST_LOWER
            } else {
                AudioManager.ADJUST_RAISE
            }
            getSystemService(AudioManager::class.java)
                .adjustStreamVolume(AudioManager.STREAM_MUSIC, direction, 0)
            publishMediaState()
            return true
        }
        val controller = mediaController ?: return false
        when (command) {
            "toggle" -> if (controller.playbackState?.state == PlaybackState.STATE_PLAYING) {
                controller.transportControls.pause()
            } else {
                controller.transportControls.play()
            }
            "previous" -> controller.transportControls.skipToPrevious()
            "next" -> controller.transportControls.skipToNext()
            else -> return false
        }
        return true
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        val app = when (sbn.packageName) {
            "com.whatsapp" -> "WhatsApp"
            "com.google.android.apps.messaging", "com.android.mms" -> "SMS"
            else -> return
        }
        if (sbn.notification.flags and Notification.FLAG_GROUP_SUMMARY != 0) return

        val extras = sbn.notification.extras ?: return
        val contact = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim().orEmpty()
        val message = (
            extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
                ?: extras.getCharSequence(Notification.EXTRA_TEXT)
                ?: extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)?.joinToString(" ")
            )?.toString()?.trim().orEmpty()
        if (message.isBlank()) return

        val intent = android.content.Intent(ACTION_NOTIFICATION)
            .setPackage(packageName)
            .putExtra(EXTRA_SOURCE, app)
            .putExtra(EXTRA_CONTACT, contact)
            .putExtra(EXTRA_MESSAGE, message)
        sendBroadcast(intent)
    }

    companion object {
        @Volatile private var instance: NotificationRelayService? = null

        const val ACTION_NOTIFICATION = "com.example.bike_navigation.SHOW_NOTIFICATION"
        const val ACTION_MEDIA_CHANGED = "com.example.bike_navigation.MEDIA_CHANGED"
        const val EXTRA_SOURCE = "source"
        const val EXTRA_CONTACT = "contact"
        const val EXTRA_MESSAGE = "message"
        const val EXTRA_MEDIA_PLAYING = "playing"
        const val EXTRA_MEDIA_VOLUME = "volume"
        const val EXTRA_MEDIA_TITLE = "title"
        const val EXTRA_MEDIA_ARTIST = "artist"
        const val EXTRA_MEDIA_SOURCE = "source"

        fun currentMediaState(): Map<String, Any> = instance?.currentMediaState()
            ?: mapOf("playing" to false, "volume" to 50, "title" to "", "artist" to "", "source" to "")

        fun controlMedia(command: String): Boolean = instance?.controlMedia(command) ?: false
    }
}
