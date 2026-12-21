package com.example.bike_navigation

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanSettings
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import java.nio.charset.StandardCharsets
import java.util.UUID

/** Keeps the wearable's media controls connected after the Flutter UI closes. */
class WearableMediaService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private var gatt: BluetoothGatt? = null
    private var characteristic: BluetoothGattCharacteristic? = null
    private var scanning = false
    private var notificationsReady = false

    private val mediaReceiver = object : android.content.BroadcastReceiver() {
        override fun onReceive(context: android.content.Context?, intent: Intent?) {
            if (intent?.action != NotificationRelayService.ACTION_MEDIA_CHANGED) return
            sendMediaState(
                intent.getBooleanExtra(NotificationRelayService.EXTRA_MEDIA_PLAYING, false),
                intent.getIntExtra(NotificationRelayService.EXTRA_MEDIA_VOLUME, 50),
                intent.getStringExtra(NotificationRelayService.EXTRA_MEDIA_TITLE).orEmpty(),
                intent.getStringExtra(NotificationRelayService.EXTRA_MEDIA_ARTIST).orEmpty(),
                intent.getStringExtra(NotificationRelayService.EXTRA_MEDIA_SOURCE).orEmpty(),
            )
        }
    }

    private val scanCallback = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: android.bluetooth.le.ScanResult) {
            stopScan()
            connect(result.device)
        }

        override fun onScanFailed(errorCode: Int) {
            scanning = false
            retryLater()
        }
    }

    private val gattCallback = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(server: BluetoothGatt, status: Int, newState: Int) {
            if (newState == BluetoothProfile.STATE_CONNECTED && status == BluetoothGatt.GATT_SUCCESS) {
                gatt = server
                server.discoverServices()
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                if (gatt === server) gatt = null
                characteristic = null
                notificationsReady = false
                server.close()
                retryLater()
            }
        }

        override fun onServicesDiscovered(server: BluetoothGatt, status: Int) {
            if (status != BluetoothGatt.GATT_SUCCESS) {
                server.disconnect()
                return
            }
            characteristic = server.getService(SERVICE_UUID)?.getCharacteristic(CHARACTERISTIC_UUID)
            if (characteristic == null) {
                server.disconnect()
                return
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP && !server.requestMtu(185)) {
                enableNotifications(server)
            }
        }

        override fun onMtuChanged(server: BluetoothGatt, mtu: Int, status: Int) {
            enableNotifications(server)
        }

        override fun onDescriptorWrite(
            server: BluetoothGatt,
            descriptor: BluetoothGattDescriptor,
            status: Int,
        ) {
            if (status != BluetoothGatt.GATT_SUCCESS) return
            notificationsReady = true
            sendCurrentMediaState()
            scheduleHeartbeat()
        }

        override fun onCharacteristicChanged(
            server: BluetoothGatt,
            changed: BluetoothGattCharacteristic,
            value: ByteArray,
        ) {
            if (value.size >= 2 && (value[0].toInt() and 0xff) == 0x0C) {
                when (value[1].toInt() and 0xff) {
                    1 -> NotificationRelayService.controlMedia("toggle")
                    2 -> NotificationRelayService.controlMedia("previous")
                    3 -> NotificationRelayService.controlMedia("next")
                    4 -> NotificationRelayService.controlMedia("volumeDown")
                    5 -> NotificationRelayService.controlMedia("volumeUp")
                    6 -> showAssistantLaunchAction()
                }
            }
        }

        @Suppress("DEPRECATION")
        override fun onCharacteristicChanged(server: BluetoothGatt, changed: BluetoothGattCharacteristic) {
            onCharacteristicChanged(server, changed, changed.value ?: byteArrayOf())
        }
    }

    private val heartbeat = object : Runnable {
        override fun run() {
            if (notificationsReady) write(byteArrayOf(0x08))
            handler.postDelayed(this, 4_000L)
        }
    }

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
        startForeground(NOTIFICATION_ID, buildNotification())
        val filter = android.content.IntentFilter(NotificationRelayService.ACTION_MEDIA_CHANGED)
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(mediaReceiver, filter, RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(mediaReceiver, filter)
        }
        startScan()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int = START_STICKY

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        stopScan()
        try {
            unregisterReceiver(mediaReceiver)
        } catch (_: IllegalArgumentException) {
            // Receiver was not registered.
        }
        gatt?.disconnect()
        gatt?.close()
        gatt = null
        super.onDestroy()
    }

    private fun startScan() {
        if (scanning || gatt != null) return
        val adapter = getSystemService(android.bluetooth.BluetoothManager::class.java)?.adapter
        val scanner = adapter?.bluetoothLeScanner ?: run {
            retryLater()
            return
        }
        try {
            scanning = true
            scanner.startScan(
                listOf(ScanFilter.Builder().setServiceUuid(android.os.ParcelUuid(SERVICE_UUID)).build()),
                ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(),
                scanCallback,
            )
            handler.postDelayed({ if (scanning) { stopScan(); retryLater() } }, 12_000L)
        } catch (_: SecurityException) {
            scanning = false
            retryLater()
        }
    }

    private fun stopScan() {
        if (!scanning) return
        scanning = false
        try {
            getSystemService(android.bluetooth.BluetoothManager::class.java)
                ?.adapter?.bluetoothLeScanner?.stopScan(scanCallback)
        } catch (_: SecurityException) {
            // Bluetooth permissions can be revoked while the service is alive.
        }
    }

    private fun connect(device: BluetoothDevice) {
        try {
            gatt = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                device.connectGatt(this, false, gattCallback, BluetoothDevice.TRANSPORT_LE)
            } else {
                @Suppress("DEPRECATION")
                device.connectGatt(this, false, gattCallback)
            }
        } catch (_: SecurityException) {
            retryLater()
        }
    }

    private fun enableNotifications(server: BluetoothGatt) {
        val mediaCharacteristic = characteristic ?: return
        try {
            server.setCharacteristicNotification(mediaCharacteristic, true)
            val cccd = mediaCharacteristic.getDescriptor(CCCD_UUID) ?: run {
                notificationsReady = true
                sendCurrentMediaState()
                scheduleHeartbeat()
                return
            }
            @Suppress("DEPRECATION")
            cccd.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
            @Suppress("DEPRECATION")
            server.writeDescriptor(cccd)
        } catch (_: SecurityException) {
            server.disconnect()
        }
    }

    private fun retryLater() {
        handler.removeCallbacks(retryScan)
        handler.postDelayed(retryScan, 2_500L)
    }

    private val retryScan = Runnable { startScan() }

    private fun scheduleHeartbeat() {
        handler.removeCallbacks(heartbeat)
        handler.postDelayed(heartbeat, 4_000L)
    }

    private fun sendCurrentMediaState() {
        val state = NotificationRelayService.currentMediaState()
        sendMediaState(
            state["playing"] as? Boolean ?: false,
            state["volume"] as? Int ?: 50,
            state["title"] as? String ?: "",
            state["artist"] as? String ?: "",
            state["source"] as? String ?: "",
        )
    }

    private fun sendMediaState(playing: Boolean, volume: Int, title: String, artist: String, source: String) {
        if (!notificationsReady) return
        val titleBytes = utf8Prefix(title, 48)
        val artistBytes = utf8Prefix(artist, 32)
        val sourceBytes = utf8Prefix(source, 20)
        val packet = byteArrayOf(
            0x0B, if (playing) 1 else 0, volume.coerceIn(0, 100).toByte(),
            titleBytes.size.toByte(), artistBytes.size.toByte(), sourceBytes.size.toByte(),
        ) + titleBytes + artistBytes + sourceBytes
        write(packet)
    }

    private fun utf8Prefix(value: String, maximumBytes: Int): ByteArray {
        val out = ArrayList<Byte>()
        var index = 0
        while (index < value.length) {
            val codePoint = Character.codePointAt(value, index)
            val text = String(Character.toChars(codePoint))
            val encoded = text.toByteArray(StandardCharsets.UTF_8)
            if (out.size + encoded.size > maximumBytes) break
            encoded.forEach(out::add)
            index += Character.charCount(codePoint)
        }
        return out.toByteArray()
    }

    @Suppress("DEPRECATION")
    private fun write(bytes: ByteArray) {
        val server = gatt ?: return
        val mediaCharacteristic = characteristic ?: return
        try {
            mediaCharacteristic.writeType = BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
            mediaCharacteristic.value = bytes
            server.writeCharacteristic(mediaCharacteristic)
        } catch (_: SecurityException) {
            server.disconnect()
        }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Connexion à l’écran vélo",
            NotificationManager.IMPORTANCE_LOW,
        ).apply { description = "Maintient les commandes musique actives sur l’écran du vélo." }
        val assistantChannel = NotificationChannel(
            ASSISTANT_CHANNEL_ID,
            "Assistant depuis l’écran vélo",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "Affiche une alerte lorsque l’appui long sur l’écran vélo demande Gemini."
        }
        getSystemService(NotificationManager::class.java).apply {
            createNotificationChannel(channel)
            createNotificationChannel(assistantChannel)
        }
    }

    private fun showAssistantLaunchAction() {
        val launchIntent = Intent(this, MainActivity::class.java)
            .putExtra(MainActivity.EXTRA_LAUNCH_ASSISTANT, true)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val pendingIntent = PendingIntent.getActivity(this, 61, launchIntent, flags)
        val notification = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, ASSISTANT_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this).setPriority(Notification.PRIORITY_HIGH)
        }
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .setContentTitle("Ouvrir Gemini")
            .setContentText("Appui long détecté sur l’écran vélo")
            .setCategory(Notification.CATEGORY_REMINDER)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)
            .addAction(0, "Ouvrir Gemini", pendingIntent)
            .build()
        getSystemService(NotificationManager::class.java)
            .notify(ASSISTANT_NOTIFICATION_ID, notification)
    }

    private fun buildNotification(assistantAction: PendingIntent? = null): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        builder
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .setContentTitle("Commandes musique actives")
            .setContentText("Connexion à l’écran vélo en arrière-plan")
            .setOngoing(true)
        if (assistantAction != null) {
            builder.addAction(0, "Ouvrir l’assistant", assistantAction)
                .setContentText("Appui long détecté — touche pour ouvrir Gemini")
        }
        return builder.build()
    }

    companion object {
        const val ACTION_START = "com.example.bike_navigation.START_WEARABLE_MEDIA"
        private const val CHANNEL_ID = "wearable_media_connection"
        private const val ASSISTANT_CHANNEL_ID = "wearable_assistant_launch"
        private const val NOTIFICATION_ID = 4201
        private const val ASSISTANT_NOTIFICATION_ID = 4202
        private val SERVICE_UUID: UUID = UUID.fromString("12345678-1234-1234-1234-1234567890ab")
        private val CHARACTERISTIC_UUID: UUID = UUID.fromString("87654321-4321-4321-4321-ba0987654321")
        private val CCCD_UUID: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
    }
}
