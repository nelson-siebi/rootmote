package com.rootmote.app

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.OutputStream
import java.util.UUID

class MainActivity : FlutterActivity() {
    private val btChannelName = "com.rootmote/bluetooth"
    private val hapticChannelName = "com.rootmote/haptics"

    // Standard Serial Port Profile (SPP) UUID
    private val sppUuid: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")

    private var btSocket: BluetoothSocket? = null
    private var btOut: OutputStream? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, btChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getPaired" -> result.success(getPairedDevices())
                    "connect" -> {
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
                    else -> result.notImplemented()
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

    @SuppressLint("MissingPermission")
    private fun getPairedDevices(): List<Map<String, String>> {
        val mgr = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter: BluetoothAdapter? = mgr?.adapter
        val bonded = adapter?.bondedDevices ?: return emptyList()
        return bonded.map { dev ->
            mapOf(
                "name" to (dev.name ?: "Appareil Bluetooth"),
                "address" to dev.address
            )
        }
    }

    @SuppressLint("MissingPermission")
    private fun connectRfcomm(address: String, channel: Int): Boolean {
        disconnectBt()
        return try {
            val mgr = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
            val adapter = mgr?.adapter ?: return false
            val device = adapter.getRemoteDevice(address)
            val socket = try {
                // Direct RFCOMM channel connection matching RootMote server (channel 4)
                val method = device.javaClass.getMethod("createRfcommSocket", Int::class.javaPrimitiveType)
                method.invoke(device, channel) as BluetoothSocket
            } catch (_: Exception) {
                device.createRfcommSocketToServiceRecord(sppUuid)
            }
            adapter.cancelDiscovery()
            socket.connect()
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

    override fun onDestroy() {
        disconnectBt()
        super.onDestroy()
    }
}
