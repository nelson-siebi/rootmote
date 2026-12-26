package com.rootmote.rootmote_mobile

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.BroadcastReceiver
import android.content.Context
import android.app.Activity
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import android.os.StrictMode
import android.provider.OpenableColumns
import android.provider.Settings
import android.webkit.MimeTypeMap
import java.io.ByteArrayOutputStream
import java.io.File
import android.graphics.Bitmap
import android.graphics.ImageFormat
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.YuvImage
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.PowerManager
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

    private var btChannel: MethodChannel? = null
    private var btSocket: BluetoothSocket? = null
    private var btOut: OutputStream? = null
    private var btReaderThread: Thread? = null
    private val btWriteExecutor = java.util.concurrent.Executors.newSingleThreadExecutor()
    private var pendingBtResult: MethodChannel.Result? = null
    private var pendingCamResult: MethodChannel.Result? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private val pickRequestCode = 4044
    private var pendingPickMultiResult: MethodChannel.Result? = null
    private val pickMultiRequestCode = 4046
    private var pendingScreenResult: MethodChannel.Result? = null
    private val screenRequestCode = 4045
    private var keepAliveChannel: MethodChannel? = null
    private var mediaReceiver: BroadcastReceiver? = null

    private var screenChannel: MethodChannel? = null

    private var camChannel: MethodChannel? = null
    private var camDevice: CameraDevice? = null
    private var camSession: CameraCaptureSession? = null
    private var camReader: ImageReader? = null
    private var camThread: HandlerThread? = null
    private var camReqBuilder: CaptureRequest.Builder? = null
    private var lastCamMs: Long = 0L

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        btChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, btChannelName)
        btChannel?.setMethodCallHandler { call, result ->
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
                            btWriteExecutor.execute {
                                val ok = try {
                                    val out = btOut
                                    if (out != null) {
                                        out.write(bytes)
                                        out.flush()
                                        true
                                    } else {
                                        false
                                    }
                                } catch (_: Exception) {
                                    disconnectBt()
                                    runOnUiThread {
                                        btChannel?.invokeMethod("onDisconnected", null)
                                    }
                                    false
                                }
                                runOnUiThread { result.success(ok) }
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

        if (mediaReceiver == null) {
            mediaReceiver = object : BroadcastReceiver() {
                override fun onReceive(context: Context?, intent: Intent?) {
                    val vk = intent?.getIntExtra("vk", 0) ?: 0
                    if (vk != 0) {
                        keepAliveChannel?.invokeMethod("mediaKey", vk)
                    }
                }
            }
            val filter = IntentFilter("com.rootmote.MEDIA_ACTION")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(mediaReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                registerReceiver(mediaReceiver, filter)
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.rootmote/files")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickFile" -> {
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
                    }
                    "pickFiles" -> {
                        if (pendingPickMultiResult != null) {
                            result.success(emptyList<String>())
                            return@setMethodCallHandler
                        }
                        pendingPickMultiResult = result
                        try {
                            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "*/*"
                                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                            }
                            @Suppress("DEPRECATION")
                            startActivityForResult(intent, pickMultiRequestCode)
                        } catch (_: Exception) {
                            pendingPickMultiResult = null
                            result.success(emptyList<String>())
                        }
                    }
                    "openFile" -> {
                        val path = call.argument<String>("path") ?: ""
                        try {
                            val f = File(path)
                            val ext = f.extension.lowercase()
                            val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "*/*"
                            val uri = try {
                                androidx.core.content.FileProvider.getUriForFile(
                                    this,
                                    "$packageName.fileprovider",
                                    f
                                )
                            } catch (_: Exception) {
                                StrictMode.setVmPolicy(StrictMode.VmPolicy.Builder().build())
                                Uri.fromFile(f)
                            }
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, mime)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivity(Intent.createChooser(intent, "Ouvrir avec"))
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "getAppInfo" -> {
                        try {
                            val pInfo = packageManager.getPackageInfo(packageName, 0)
                            val vCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                pInfo.longVersionCode
                            } else {
                                @Suppress("DEPRECATION")
                                pInfo.versionCode.toLong()
                            }
                            val is64 = Build.SUPPORTED_64_BIT_ABIS.isNotEmpty()
                            result.success(
                                mapOf(
                                    "versionName" to (pInfo.versionName ?: "0.2.0"),
                                    "versionCode" to vCode,
                                    "lastUpdateTimeMs" to pInfo.lastUpdateTime,
                                    "is64Bit" to is64
                                )
                            )
                        } catch (_: Exception) {
                            result.success(emptyMap<String, Any>())
                        }
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path") ?: ""
                        try {
                            val file = File(path)
                            val uri = androidx.core.content.FileProvider.getUriForFile(
                                this,
                                "$packageName.fileprovider",
                                file
                            )
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "openUrl" -> {
                        val url = call.argument<String>("url") ?: ""
                        try {
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "shareFile" -> {
                        val path = call.argument<String>("path") ?: ""
                        try {
                            val f = File(path)
                            val ext = f.extension.lowercase()
                            val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "*/*"
                            val uri = androidx.core.content.FileProvider.getUriForFile(
                                this,
                                "$packageName.fileprovider",
                                f
                            )
                            val intent = Intent(Intent.ACTION_SEND).apply {
                                type = mime
                                putExtra(Intent.EXTRA_STREAM, uri)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivity(Intent.createChooser(intent, "Partager le fichier"))
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        screenChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.rootmote/screen")
        ScreenCaptureService.onFrameListener = { bytes ->
            screenChannel?.invokeMethod("onFrame", bytes)
        }
        ScreenCaptureService.onStoppedListener = {
            screenChannel?.invokeMethod("onStopped", null)
        }
        screenChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    if (ScreenCaptureService.isRunning) {
                        result.success(true)
                        return@setMethodCallHandler
                    }
                    if (pendingScreenResult != null) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    pendingScreenResult = result
                    try {
                        val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                        @Suppress("DEPRECATION")
                        startActivityForResult(mpm.createScreenCaptureIntent(), screenRequestCode)
                    } catch (_: Exception) {
                        pendingScreenResult = null
                        result.success(false)
                    }
                }
                "stop" -> {
                    stopScreenCapture()
                    result.success(true)
                }
                "isRunning" -> {
                    result.success(ScreenCaptureService.isRunning)
                }
                "configure" -> {
                    val quality = call.argument<Int>("quality") ?: 72
                    val maxWidth = call.argument<Int>("maxWidth") ?: 960
                    val minFrameMs = (call.argument<Int>("minFrameMs") ?: 50).toLong()
                    ScreenCaptureService.configure(quality, maxWidth, minFrameMs)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        camChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.rootmote/camera")
        camChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    val front = call.argument<Boolean>("front") ?: false
                    val torch = call.argument<Boolean>("torch") ?: false
                    if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA)
                        != PackageManager.PERMISSION_GRANTED
                    ) {
                        result.success(false)
                    } else {
                        startNativeCamera(front, torch)
                        result.success(true)
                    }
                }
                "setTorch" -> {
                    val torch = call.argument<Boolean>("torch") ?: false
                    try {
                        camReqBuilder?.set(
                            CaptureRequest.FLASH_MODE,
                            if (torch) CaptureRequest.FLASH_MODE_TORCH else CaptureRequest.FLASH_MODE_OFF
                        )
                        camReqBuilder?.let { b ->
                            camSession?.setRepeatingRequest(b.build(), null, Handler(camThread!!.looper))
                        }
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "stop" -> {
                    stopNativeCamera()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        keepAliveChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.rootmote/keepalive")
        keepAliveChannel?.setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        val pcName = call.argument<String>("name") ?: "PC"
                        try {
                            val svc = Intent(this, KeepAliveService::class.java).apply {
                                putExtra("pcName", pcName)
                            }
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                startForegroundService(svc)
                            } else {
                                startService(svc)
                            }
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "stop" -> {
                        try {
                            stopService(Intent(this, KeepAliveService::class.java))
                        } catch (_: Exception) {}
                        result.success(true)
                    }
                    "updateTransfer" -> {
                        try {
                            val svc = Intent(this, KeepAliveService::class.java).apply {
                                action = "com.rootmote.UPDATE_TRANSFER"
                                putExtra("title", call.argument<String>("title") ?: "Transfert RootMote")
                                putExtra("subtitle", call.argument<String>("subtitle") ?: "")
                                putExtra("progress", call.argument<Int>("progress") ?: 0)
                            }
                            startService(svc)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "clearTransfer" -> {
                        try {
                            val svc = Intent(this, KeepAliveService::class.java).apply {
                                action = "com.rootmote.CLEAR_TRANSFER"
                            }
                            startService(svc)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "requestNotificationPermission" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                            ContextCompat.checkSelfPermission(
                                this,
                                Manifest.permission.POST_NOTIFICATIONS
                            ) != PackageManager.PERMISSION_GRANTED
                        ) {
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                4047
                            )
                        }
                        result.success(true)
                    }
                    "isIgnoringBatteryOptimizations" -> {
                        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                        val ignoring = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            pm?.isIgnoringBatteryOptimizations(packageName) == true
                        } else {
                            true
                        }
                        result.success(ignoring)
                    }
                    "requestIgnoreBatteryOptimizations" -> {
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                                if (pm?.isIgnoringBatteryOptimizations(packageName) != true) {
                                    @SuppressLint("BatteryLife")
                                    val intent = Intent(
                                        Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                        Uri.parse("package:$packageName")
                                    )
                                    startActivity(intent)
                                }
                            }
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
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
            val input = socket.inputStream
            val reader = Thread {
                val lenBuf = ByteArray(2)
                try {
                    while (!Thread.currentThread().isInterrupted && btSocket === socket) {
                        if (!readExact(input, lenBuf)) break
                        val frameLen = (lenBuf[0].toInt() and 0xFF) or
                            ((lenBuf[1].toInt() and 0xFF) shl 8)
                        if (frameLen <= 0 || frameLen > 65_535) break
                        val payload = ByteArray(frameLen)
                        if (!readExact(input, payload)) break
                        runOnUiThread {
                            btChannel?.invokeMethod("onData", payload)
                        }
                    }
                } catch (_: Exception) {
                } finally {
                    if (btSocket === socket) {
                        disconnectBt()
                        runOnUiThread {
                            btChannel?.invokeMethod("onDisconnected", null)
                        }
                    }
                }
            }.apply {
                isDaemon = true
                name = "RootMoteBtReader"
                start()
            }
            btReaderThread = reader
            true
        } catch (_: Exception) {
            disconnectBt()
            false
        }
    }

    private fun readExact(input: java.io.InputStream, buf: ByteArray): Boolean {
        var offset = 0
        while (offset < buf.size) {
            val n = input.read(buf, offset, buf.size - offset)
            if (n <= 0) return false
            offset += n
        }
        return true
    }

    private fun disconnectBt() {
        val oldReader = btReaderThread
        btReaderThread = null
        try { oldReader?.interrupt() } catch (_: Exception) {}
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
        if (requestCode == screenRequestCode) {
            val res = pendingScreenResult
            pendingScreenResult = null
            if (resultCode != Activity.RESULT_OK || data == null) {
                res?.success(false)
                return
            }
            startScreenCapture(resultCode, data)
            res?.success(true)
            return
        }
        if (requestCode == pickMultiRequestCode) {
            val res = pendingPickMultiResult
            pendingPickMultiResult = null
            if (resultCode != Activity.RESULT_OK || data == null) {
                res?.success(emptyList<String>())
                return
            }
            val uris = mutableListOf<Uri>()
            data.clipData?.let { clip ->
                for (i in 0 until clip.itemCount) {
                    clip.getItemAt(i).uri?.let { uris.add(it) }
                }
            } ?: data.data?.let { uris.add(it) }
            Thread {
                val paths = uris.mapNotNull { copyUriToCache(it) }
                runOnUiThread { res?.success(paths) }
            }.start()
            return
        }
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

    private fun startScreenCapture(resultCode: Int, data: Intent) {
        ScreenCaptureService.start(this, resultCode, data)
    }

    private fun stopScreenCapture() {
        ScreenCaptureService.stop(this)
    }

    @SuppressLint("MissingPermission")
    private fun startNativeCamera(front: Boolean, torch: Boolean) {
        stopNativeCamera()
        val mgr = getSystemService(Context.CAMERA_SERVICE) as? CameraManager ?: return
        val targetFacing = if (front) {
            CameraCharacteristics.LENS_FACING_FRONT
        } else {
            CameraCharacteristics.LENS_FACING_BACK
        }
        val camId = mgr.cameraIdList.firstOrNull { id ->
            mgr.getCameraCharacteristics(id).get(CameraCharacteristics.LENS_FACING) == targetFacing
        } ?: mgr.cameraIdList.firstOrNull() ?: return

        val ht = HandlerThread("RootMoteCam").apply { start() }
        camThread = ht
        val handler = Handler(ht.looper)

        val w = 640
        val h = 480
        val reader = ImageReader.newInstance(w, h, ImageFormat.YUV_420_888, 2)
        camReader = reader
        reader.setOnImageAvailableListener({ r ->
            val img = r.acquireLatestImage() ?: return@setOnImageAvailableListener
            try {
                val now = System.currentTimeMillis()
                if (now - lastCamMs < 110) return@setOnImageAvailableListener
                lastCamMs = now

                val yBuf = img.planes[0].buffer
                val uBuf = img.planes[1].buffer
                val vBuf = img.planes[2].buffer
                val ySize = yBuf.remaining()
                val uSize = uBuf.remaining()
                val vSize = vBuf.remaining()
                val nv21 = ByteArray(ySize + uSize + vSize)
                yBuf.get(nv21, 0, ySize)
                vBuf.get(nv21, ySize, vSize)
                uBuf.get(nv21, ySize + vSize, uSize)

                val yuv = YuvImage(nv21, ImageFormat.NV21, img.width, img.height, null)
                val out = ByteArrayOutputStream()
                yuv.compressToJpeg(Rect(0, 0, img.width, img.height), 55, out)
                val bytes = out.toByteArray()
                runOnUiThread {
                    camChannel?.invokeMethod("onFrame", bytes)
                }
            } catch (_: Exception) {
            } finally {
                img.close()
            }
        }, handler)

        mgr.openCamera(camId, object : CameraDevice.StateCallback() {
            override fun onOpened(device: CameraDevice) {
                camDevice = device
                try {
                    val req = device.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                        addTarget(reader.surface)
                        set(CaptureRequest.CONTROL_MODE, CaptureRequest.CONTROL_MODE_AUTO)
                        if (!front && torch) {
                            set(CaptureRequest.FLASH_MODE, CaptureRequest.FLASH_MODE_TORCH)
                        }
                    }
                    camReqBuilder = req
                    @Suppress("DEPRECATION")
                    device.createCaptureSession(
                        listOf(reader.surface),
                        object : CameraCaptureSession.StateCallback() {
                            override fun onConfigured(session: CameraCaptureSession) {
                                camSession = session
                                try {
                                    session.setRepeatingRequest(req.build(), null, handler)
                                } catch (_: Exception) {}
                            }
                            override fun onConfigureFailed(session: CameraCaptureSession) {}
                        },
                        handler
                    )
                } catch (_: Exception) {
                    stopNativeCamera()
                }
            }

            override fun onDisconnected(device: CameraDevice) {
                stopNativeCamera()
            }

            override fun onError(device: CameraDevice, error: Int) {
                stopNativeCamera()
            }
        }, handler)
    }

    private fun stopNativeCamera() {
        try { camSession?.close() } catch (_: Exception) {}
        try { camDevice?.close() } catch (_: Exception) {}
        try { camReader?.close() } catch (_: Exception) {}
        try { camThread?.quitSafely() } catch (_: Exception) {}
        camSession = null
        camDevice = null
        camReader = null
        camThread = null
        camReqBuilder = null
    }

    override fun onDestroy() {
        try {
            mediaReceiver?.let { unregisterReceiver(it) }
        } catch (_: Exception) {}
        mediaReceiver = null
        ScreenCaptureService.onFrameListener = null
        ScreenCaptureService.onStoppedListener = null
        btChannel = null
        if (!isChangingConfigurations) {
            stopNativeCamera()
            disconnectBt()
            btWriteExecutor.shutdownNow()
        }
        super.onDestroy()
    }
}
