package com.rootmote.rootmote_mobile

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.OpenableColumns
import android.provider.Settings
import java.io.File
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.OutputStream
import java.util.UUID

class MainActivity : FlutterActivity() {
    private val btChannelName = "com.rootmote/bluetooth"
    private val hapticChannelName = "com.rootmote/haptics"
    private val btPermRequestCode = 4042

    // Standard Serial Port Profile (SPP) UUID
    private val sppUuid: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")

    private var btSocket: BluetoothSocket? = null
    private var btOut: OutputStream? = null
    private var pendingBtResult: MethodChannel.Result? = null
    private var pendingCamResult: MethodChannel.Result? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private val pickRequestCode = 4044

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, btChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getPaired" -> {
                        if (!hasBluetoothPermission()) {
                            pendingBtResult = result
                            requestBluetoothPermissions()
                        } else {
                            result.success(getPairedDevices())
                        }
                    }
                    "connect" -> {
                        if (!hasBluetoothPermission()) {
                            requestBluetoothPermissions()
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val address = call.argument<String>("address") ?: ""
                        val channel = call.argument<Int>("channel") ?: 4
                        Thread {
                            val ok = connectRfcomm(address, channel)
                            runOnUiThread { result.success(ok) }
                        }.start()
                    }
                    "send" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        if (bytes != null) {
                            try {
                                btOut?.write(bytes)
                                btOut?.flush()
                                result.success(true)
                            } catch (e: Exception) {
                                result.success(false)
                            }
                        } else {
                            result.success(false)
                        }
                    }
                    "disconnect" -> {
                        disconnectBt()
                        result.success(true)
                    }
                    "openSettings" -> {
                        try {
                            startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "requestCamera" -> {
                        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA)
                            == PackageManager.PERMISSION_GRANTED
                        ) {
                            result.success(true)
                        } else {
                            pendingCamResult = result
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.CAMERA),
                                4043
                            )
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.rootmote/files")
            .setMethodCallHandler { call, result ->
                if (call.method == "pickFile") {
                    if (pendingPickResult != null) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    pendingPickResult = result
                    try {
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, pickRequestCode)
                    } catch (_: Exception) {
                        pendingPickResult = null
                        result.success(null)
                    }
                } else {
                    result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, hapticChannelName)
            .setMethodCallHandler { call, result ->
                if (call.method == "vibrate") {
                    val duration = (call.argument<Int>("durationMs") ?: 60).toLong()
                    val amplitude = (call.argument<Int>("amplitude") ?: 128).coerceIn(1, 255)
                    triggerVibration(duration, amplitude)
                    result.success(true)
                } else {
                    result.notImplemented()
                }
            }
    }

    private fun hasBluetoothPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.BLUETOOTH_CONNECT
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun requestBluetoothPermissions() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(
                    Manifest.permission.BLUETOOTH_CONNECT,
                    Manifest.permission.BLUETOOTH_SCAN
                ),
                btPermRequestCode
            )
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == btPermRequestCode) {
            val pending = pendingBtResult
            pendingBtResult = null
            if (pending != null) {
                if (hasBluetoothPermission()) {
                    pending.success(getPairedDevices())
                } else {
                    pending.success(emptyList<Map<String, String>>())
                }
            }
        } else if (requestCode == 4043) {
            val pending = pendingCamResult
            pendingCamResult = null
            val granted = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.CAMERA
            ) == PackageManager.PERMISSION_GRANTED
            pending?.success(granted)
        }
    }

    @SuppressLint("MissingPermission")
    private fun getPairedDevices(): List<Map<String, String>> {
        return try {
            val mgr = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
            val adapter: BluetoothAdapter? = mgr?.adapter
            val bonded = adapter?.bondedDevices ?: return emptyList()
            bonded.map { dev ->
                mapOf(
                    "name" to (dev.name ?: "Appareil Bluetooth"),
                    "address" to dev.address
                )
            }
        } catch (_: SecurityException) {
            emptyList()
        }
    }

    @SuppressLint("MissingPermission")
    private fun connectRfcomm(address: String, channel: Int): Boolean {
        disconnectBt()
        return try {
            val mgr = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
            val adapter = mgr?.adapter ?: return false
            val device = adapter.getRemoteDevice(address)
            adapter.cancelDiscovery()

            val socket = try {
                val s = device.createRfcommSocketToServiceRecord(sppUuid)
                s.connect()
                s
            } catch (_: Exception) {
                val method = device.javaClass.getMethod("createRfcommSocket", Int::class.javaPrimitiveType)
                val s = method.invoke(device, channel) as BluetoothSocket
                s.connect()
                s
            }
            btSocket = socket
            btOut = socket.outputStream
            true
        } catch (_: Exception) {
            disconnectBt()
            false
        }
    }

    private fun disconnectBt() {
        try { btOut?.close() } catch (_: Exception) {}
        try { btSocket?.close() } catch (_: Exception) {}
        btOut = null
        btSocket = null
    }

    private fun triggerVibration(durationMs: Long, amplitude: Int) {
        val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val vm = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
            vm?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        } ?: return

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vibrator.vibrate(VibrationEffect.createOneShot(durationMs, amplitude))
        } else {
            @Suppress("DEPRECATION")
            vibrator.vibrate(durationMs)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != pickRequestCode) return
        val res = pendingPickResult
        pendingPickResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            res?.success(null)
            return
        }
        Thread {
            val path = copyUriToCache(uri)
            runOnUiThread { res?.success(path) }
        }.start()
    }

    private fun copyUriToCache(uri: Uri): String? {
        return try {
            var name = "fichier_${System.currentTimeMillis()}"
            contentResolver.query(uri, null, null, null, null)?.use { c ->
                val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0 && c.moveToFirst()) {
                    c.getString(idx)?.let { if (it.isNotBlank()) name = it }
                }
            }
            val dir = File(cacheDir, "rootmote_uploads").apply { mkdirs() }
            val out = File(dir, name.replace("/", "_"))
            contentResolver.openInputStream(uri)?.use { input ->
                out.outputStream().use { output -> input.copyTo(output, 65536) }
            } ?: return null
            out.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    override fun onDestroy() {
        disconnectBt()
        super.onDestroy()
    }
}
