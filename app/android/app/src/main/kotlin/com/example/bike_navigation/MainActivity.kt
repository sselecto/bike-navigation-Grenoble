package com.example.bike_navigation

import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import android.speech.tts.TextToSpeech
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class MainActivity : FlutterActivity() {
    private var speech: TextToSpeech? = null
    private var speechReady = false
    private var notificationChannel: MethodChannel? = null
    private var mediaChannel: MethodChannel? = null
    private var receiverRegistered = false

    private val notificationReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val source = intent?.getStringExtra(NotificationRelayService.EXTRA_SOURCE) ?: return
            val contact = intent.getStringExtra(NotificationRelayService.EXTRA_CONTACT).orEmpty()
            val message = intent.getStringExtra(NotificationRelayService.EXTRA_MESSAGE).orEmpty()
            notificationChannel?.invokeMethod(
                "incomingNotification",
                mapOf("source" to source, "contact" to contact, "message" to message),
            )
        }
    }

    private val mediaReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            mediaChannel?.invokeMethod(
                "mediaChanged",
                mapOf(
                    "playing" to (intent?.getBooleanExtra(NotificationRelayService.EXTRA_MEDIA_PLAYING, false) ?: false),
                    "volume" to (intent?.getIntExtra(NotificationRelayService.EXTRA_MEDIA_VOLUME, 50) ?: 50),
                    "title" to intent?.getStringExtra(NotificationRelayService.EXTRA_MEDIA_TITLE).orEmpty(),
                    "artist" to intent?.getStringExtra(NotificationRelayService.EXTRA_MEDIA_ARTIST).orEmpty(),
                    "source" to intent?.getStringExtra(NotificationRelayService.EXTRA_MEDIA_SOURCE).orEmpty(),
                ),
            )
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestNotificationPermissionIfNeeded()
        launchAssistantIfRequested(intent)
        speech = TextToSpeech(this) { status ->
            if (status == TextToSpeech.SUCCESS) {
                val language = speech?.setLanguage(Locale.FRANCE)
                speechReady = language != null && language >= TextToSpeech.LANG_AVAILABLE
            }
        }
    }

    private fun requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(
                arrayOf(android.Manifest.permission.POST_NOTIFICATIONS),
                REQUEST_NOTIFICATIONS,
            )
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "navigation_velo/voice")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "launchAssistant" -> {
                        result.success(launchVoiceAssistant())
                    }
                    "speak" -> {
                        if (speechReady) {
                            speech?.speak(call.arguments as? String ?: "",
                                TextToSpeech.QUEUE_FLUSH, null, "bike-turn")
                        }
                        result.success(null)
                    }
                    "keepScreenOn" -> {
                        if (call.arguments == true) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        result.success(null)
                    }
                    "stop" -> {
                        speech?.stop()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        notificationChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "navigation_velo/notifications",
        )
        notificationChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "hasAccess" -> result.success(hasNotificationAccess())
                "openSettings" -> {
                    startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        mediaChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "navigation_velo/media",
        )
        mediaChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getState" -> result.success(NotificationRelayService.currentMediaState())
                "backgroundConnection" -> {
                    if (call.arguments == true) {
                        val service = Intent(this, WearableMediaService::class.java)
                            .setAction(WearableMediaService.ACTION_START)
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(service)
                        } else {
                            startService(service)
                        }
                    } else {
                        stopService(Intent(this, WearableMediaService::class.java))
                    }
                    result.success(null)
                }
                "control" -> result.success(
                    NotificationRelayService.controlMedia(call.arguments as? String ?: ""),
                )
                else -> result.notImplemented()
            }
        }

        val filter = IntentFilter(NotificationRelayService.ACTION_NOTIFICATION)
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(notificationReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(notificationReceiver, filter)
        }
        val mediaFilter = IntentFilter(NotificationRelayService.ACTION_MEDIA_CHANGED)
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(mediaReceiver, mediaFilter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(mediaReceiver, mediaFilter)
        }
        receiverRegistered = true
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        launchAssistantIfRequested(intent)
    }

    private fun launchAssistantIfRequested(intent: Intent?) {
        if (intent?.getBooleanExtra(EXTRA_LAUNCH_ASSISTANT, false) == true) {
            intent.removeExtra(EXTRA_LAUNCH_ASSISTANT)
            launchVoiceAssistant()
        }
    }

    private fun launchVoiceAssistant(): Boolean {
        val assistantPackage = Settings.Secure.getString(contentResolver, "assistant")
            ?.substringBefore('/')
            ?.takeIf { it.isNotBlank() }
        return try {
            for (action in listOf(Intent.ACTION_VOICE_COMMAND, Intent.ACTION_ASSIST)) {
                val assistantIntent = Intent(action)
                if (!assistantPackage.isNullOrBlank()) assistantIntent.setPackage(assistantPackage)
                if (assistantIntent.resolveActivity(packageManager) != null) {
                    startActivity(assistantIntent)
                    return true
                }
            }
            false
        } catch (_: Exception) {
            false
        }
    }

    companion object {
        const val EXTRA_LAUNCH_ASSISTANT = "com.example.bike_navigation.LAUNCH_ASSISTANT"
        private const val REQUEST_NOTIFICATIONS = 4203
    }

    private fun hasNotificationAccess(): Boolean {
        val listener = ComponentName(this, NotificationRelayService::class.java)
        if (Build.VERSION.SDK_INT >= 27) {
            val manager = getSystemService(NotificationManager::class.java)
            return manager.isNotificationListenerAccessGranted(listener)
        }
        val enabled = Settings.Secure.getString(
            contentResolver,
            "enabled_notification_listeners",
        ) ?: return false
        return enabled.split(':').contains(listener.flattenToString())
    }

    override fun onDestroy() {
        if (receiverRegistered) {
            unregisterReceiver(notificationReceiver)
            unregisterReceiver(mediaReceiver)
            receiverRegistered = false
        }
        notificationChannel = null
        mediaChannel = null
        speech?.stop()
        speech?.shutdown()
        speech = null
        super.onDestroy()
    }
}
