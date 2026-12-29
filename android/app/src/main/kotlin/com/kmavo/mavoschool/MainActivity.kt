package com.kmavo.mavoschool

import android.app.*
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.IBinder
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.Bundle
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import android.print.PrintManager
import android.print.PageRange
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.TextView
import android.view.Gravity
import android.graphics.Color
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var tone: Ringtone? = null
    private var pending: MethodChannel.Result? = null
    private var pendingUid = ""
    private var launchCover: FrameLayout? = null
    private val launchHandler = Handler(Looper.getMainLooper())
    private var protectedCallLaunch = false
    private var activeCallSurface = false
    private var lastCallPayload: String? = null
    private val launchTimeout = Runnable { if (protectedCallLaunch && !activeCallSurface) closeCallSurface() }
    private val prefs get() = getSharedPreferences("school_call_audio", Context.MODE_PRIVATE)
    // flutter_local_notifications delivers its full-screen PendingIntent as
    // SELECT_NOTIFICATION. Enable the screen before Flutter initializes,
    // but never expose the school dashboard over the keyguard.
    private fun validCallPayload(source: Intent?): String? {
        if (source?.action != "SELECT_NOTIFICATION") return null
        val payload = source.getStringExtra("payload") ?: return null
        return try {
            val json = JSONObject(payload)
            val account = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .getString("flutter.school_incoming_call_account", null)
            if (account.isNullOrEmpty() || json.optString("type") != "office_call_v2" ||
                json.optString("recipientUid") != account ||
                !Regex("^[A-Za-z0-9_-]{20}$").matches(json.optString("callId"))) return null
            val raw = json.optString("expiresAt")
            val expiry = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                java.time.Instant.parse(raw).toEpochMilli()
            } else {
                val normalized = raw.replace(Regex("\\\\.\\\\d+Z$"), "Z")
                SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply {
                    timeZone = TimeZone.getTimeZone("UTC")
                }.parse(normalized)?.time ?: 0L
            }
            if (expiry <= System.currentTimeMillis() || expiry > System.currentTimeMillis() + 120000L) null else payload
        } catch (_: Exception) { null }
    }
    private fun locked(): Boolean = getSystemService(KeyguardManager::class.java).isKeyguardLocked
    private fun callFlags(enabled: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(enabled); setTurnScreenOn(enabled)
        } else {
            @Suppress("DEPRECATION")
            val flags = android.view.WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or android.view.WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            if (enabled) window.addFlags(flags) else window.clearFlags(flags)
        }
    }
    private fun cover() {
        if (launchCover != null) return
        val root = window.decorView as? ViewGroup ?: return
        val layer = FrameLayout(this).apply {
            setBackgroundColor(Color.rgb(16, 46, 40))
            isClickable = true
            isFocusable = true
            addView(TextView(this@MainActivity).apply {
                text = "MavoSchool\nIncoming voice call…"
                gravity = Gravity.CENTER
                setTextColor(Color.WHITE)
                textSize = 20f
            }, FrameLayout.LayoutParams(-1, -1))
        }
        root.addView(layer, ViewGroup.LayoutParams(-1, -1))
        launchCover = layer
    }
    private fun removeCover() {
        launchCover?.let { (it.parent as? ViewGroup)?.removeView(it) }
        launchCover = null
    }
    private fun openCallSurface(payload: String) {
        lastCallPayload = payload
        protectedCallLaunch = true
        if (!activeCallSurface) cover()
        callFlags(true)
        launchHandler.removeCallbacks(launchTimeout)
        launchHandler.postDelayed(launchTimeout, 35000L)
    }
    private fun closeCallSurface() {
        val wasProtected = protectedCallLaunch || activeCallSurface
        activeCallSurface = false
        protectedCallLaunch = false
        lastCallPayload = null
        launchHandler.removeCallbacks(launchTimeout)
        // Cover the Flutter view before removing the lock-screen flags.
        if (wasProtected && locked()) {
            cover()
            callFlags(false)
            moveTaskToBack(true)
        } else {
            callFlags(false)
            removeCover()
        }
    }
    override fun onCreate(savedInstanceState: Bundle?) {
        // Attach the cover before granting keyguard visibility.
        val payload = validCallPayload(intent)
        super.onCreate(savedInstanceState)
        if (payload != null) openCallSurface(payload)
    }
    override fun onNewIntent(intent: Intent) {
        val payload = validCallPayload(intent)
        if (payload != null) openCallSurface(payload)
        else if (protectedCallLaunch && !activeCallSurface) closeCallSurface()
        super.onNewIntent(intent)
        setIntent(intent)
    }
    override fun onResume() {
        super.onResume()
        if (!protectedCallLaunch && !activeCallSurface && !locked()) removeCover()
    }
    private fun ringtoneUri(uid: String): Uri? {
        val value = prefs.getString("tone_$uid", null)
        return if (value == "silent") null else if (value != null) Uri.parse(value)
            else RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
    }
    private fun ensureChannel(uid: String): String {
        val channel = prefs.getString("channel_$uid", "school_calls") ?: "school_calls"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val attributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()
            val spec = NotificationChannel(channel, "School incoming calls", NotificationManager.IMPORTANCE_HIGH)
            spec.setSound(ringtoneUri(uid), attributes)
            spec.enableVibration(true)
            getSystemService(NotificationManager::class.java).createNotificationChannel(spec)
        }
        return channel
    }
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "suffah/attendance_offline", io.flutter.plugin.common.StandardMethodCodec.INSTANCE, flutterEngine.dartExecutor.binaryMessenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, result ->
            try {
                val uid = call.argument<String>("uid") ?: ""
                require(AttendanceOffline.validId(uid))
                // Clearing old read-only data is permitted after sign-out;
                // every operation that reads or queues data requires that UID.
                if (call.method == "clearSchoolDownloads") {
                    AttendanceOffline.clearSchoolDownloads(this, uid)
                    result.success(true)
                    return@setMethodCallHandler
                }
                if (call.method == "clearReadCache") {
                    AttendanceOffline.clearReadCache(this, uid)
                    result.success(true)
                    return@setMethodCallHandler
                }
                require(com.google.firebase.auth.FirebaseAuth.getInstance().currentUser?.uid == uid)
                val name = call.argument<String>("name") ?: ""
                when (call.method) {
                    "schoolDownloadBytes" -> result.success(AttendanceOffline.schoolDownloadBytes(this, uid))
                    "schoolDownloadFileSizes" -> result.success(AttendanceOffline.schoolDownloadFileSizes(this, uid))
                    "offlineStorageUsage" -> result.success(AttendanceOffline.offlineStorageUsage(this, uid))
                    "uploadDiagnostics" -> result.success(AttendanceOffline.uploadDiagnostics(this, uid).toString())
                    "retryOne" -> result.success(AttendanceOffline.retryOne(this, uid, name))
                    "recheckConflict" -> result.success(AttendanceOffline.recheckConflict(this, uid, name))
                    "keepServerScore" -> result.success(AttendanceOffline.keepServerScore(this, uid, name,
                        call.argument<String>("student") ?: "", call.argument<Number>("local")?.toDouble() ?: Double.NaN,
                        call.argument<Number>("server")?.toDouble() ?: Double.NaN))
                    "keepServerAttendance" -> result.success(AttendanceOffline.keepServerAttendance(this, uid, name,
                        call.argument<String>("student") ?: "", call.argument<String>("local") ?: "",
                        call.argument<String>("server") ?: ""))
                    "removeSchoolDownload" -> {
                        AttendanceOffline.removeSchoolDownload(this, uid, name)
                        result.success(true)
                    }
                    "read" -> {
                        require(name.startsWith("cache_"))
                        result.success(AttendanceOffline.read(this, uid, name)?.toString())
                    }
                    "write" -> {
                        require(name.startsWith("cache_"))
                        AttendanceOffline.write(this, uid, name, JSONObject(call.argument<String>("data") ?: "{}"))
                        result.success(true)
                    }
                    // Separate from cache_ and job_: never clear with read-cache cleanup
                    // or send to the old root-collection WorkManager uploader.
                    "readTenantAttendanceOutbox", "writeTenantAttendanceOutbox",
                    "readTenantExamOutbox", "writeTenantExamOutbox",
                    "readTenantClassworkOutbox", "writeTenantClassworkOutbox" -> {
                        val schoolId = call.argument<String>("schoolId") ?: ""
                        require(AttendanceOffline.validId(schoolId))
                        val digest = java.security.MessageDigest.getInstance("SHA-256")
                            .digest(schoolId.toByteArray(Charsets.UTF_8))
                            .joinToString("") { "%02x".format(it.toInt() and 255) }
                        val examJournal = call.method == "readTenantExamOutbox" || call.method == "writeTenantExamOutbox"
                        val classworkJournal = call.method == "readTenantClassworkOutbox" || call.method == "writeTenantClassworkOutbox"
                        val outbox = (when {
                            classworkJournal -> "tenant_classwork_"
                            examJournal -> "tenant_exam_"
                            else -> "tenant_attendance_"
                        }) + digest
                        if (call.method == "readTenantAttendanceOutbox" || call.method == "readTenantExamOutbox" || call.method == "readTenantClassworkOutbox") {
                            result.success(AttendanceOffline.read(this, uid, outbox)?.toString())
                        } else {
                            val raw = call.argument<String>("data") ?: error("Missing outbox data")
                            require(raw.toByteArray(Charsets.UTF_8).size <= 2000000)
                            AttendanceOffline.write(this, uid, outbox, JSONObject(raw))
                            result.success(true)
                        }
                    }
                    "enqueue" -> result.success(AttendanceOffline.enqueue(this, uid, JSONObject(call.argument<String>("data") ?: "{}")))
                    "pending" -> {
                        val jobs = org.json.JSONArray()
                        for (job in AttendanceOffline.jobs(this, uid)) {
                            // Keep damaged jobs for diagnostics, without hiding
                            // other readable queued entries.
                            val data = try { AttendanceOffline.read(this, uid, job) } catch (_: Exception) { null } ?: continue
                            jobs.put(data)
                            if (data.optString("state") == "pending") AttendanceOffline.schedule(this, uid, job)
                        }
                        result.success(jobs.toString())
                    }
                    "retryRejected" -> result.success(AttendanceOffline.retryRejected(this, uid))
                    "resume" -> {
                        for (job in AttendanceOffline.jobs(this, uid)) {
                            val data = try { AttendanceOffline.read(this, uid, job) } catch (_: Exception) { null }
                            if (data?.optString("state") == "pending")
                                AttendanceOffline.schedule(this, uid, job)
                        }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) { result.error("attendance_offline", "Local attendance storage unavailable.", null) }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "suffah/android_print").setMethodCallHandler { call, result ->
            if (call.method != "printPdf") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val bytes = call.argument<ByteArray>("bytes")
            val name = call.argument<String>("name") ?: "School document"
            val pages = call.argument<Int>("pages") ?: 0
            if (bytes == null || bytes.isEmpty() || pages <= 0) {
                result.error("invalid_pdf", "PDF is not ready.", null)
                return@setMethodCallHandler
            }
            try {
                val manager = getSystemService(Context.PRINT_SERVICE) as PrintManager
                val adapter = object : PrintDocumentAdapter() {
                    override fun onLayout(
                        oldAttributes: PrintAttributes?, newAttributes: PrintAttributes?,
                        cancellationSignal: CancellationSignal, callback: LayoutResultCallback, extras: Bundle?
                    ) {
                        if (cancellationSignal.isCanceled) {
                            callback.onLayoutCancelled()
                            return
                        }
                        val info = PrintDocumentInfo.Builder(name + ".pdf")
                            .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT)
                            .setPageCount(pages).build()
                        callback.onLayoutFinished(info, oldAttributes != newAttributes)
                    }
                    override fun onWrite(
                        requestedPages: Array<out PageRange>, destination: ParcelFileDescriptor,
                        cancellationSignal: CancellationSignal, callback: WriteResultCallback
                    ) {
                        try {
                            ParcelFileDescriptor.AutoCloseOutputStream(destination).use { output ->
                                if (cancellationSignal.isCanceled) {
                                    callback.onWriteCancelled()
                                    return
                                }
                                output.write(bytes)
                            }
                            if (cancellationSignal.isCanceled) callback.onWriteCancelled()
                            else callback.onWriteFinished(arrayOf(PageRange.ALL_PAGES))
                        } catch (_: Exception) {
                            callback.onWriteFailed("Unable to write the PDF document.")
                        }
                    }
                }
                val layout = call.argument<String>("idCardLayout")
                val attributes = PrintAttributes.Builder()
                    .setMediaSize(if (layout == "individual") PrintAttributes.MediaSize("SUFFAH_CR80", "ID card 54 x 85.6 mm", 2126, 3370)
                        else if (call.argument<Boolean>("landscape") == true) PrintAttributes.MediaSize.ISO_A4.asLandscape() else PrintAttributes.MediaSize.ISO_A4)
                    .setColorMode(PrintAttributes.COLOR_MODE_COLOR)
                if (layout == "a4" || layout == "individual") {
                    attributes.setMinMargins(PrintAttributes.Margins.NO_MARGINS)
                    attributes.setDuplexMode(if (call.argument<String>("idCardFlip") == "short")
                        PrintAttributes.DUPLEX_MODE_SHORT_EDGE else PrintAttributes.DUPLEX_MODE_LONG_EDGE)
                }
                manager.print(name, adapter, attributes.build())
                result.success(null)
            } catch (e: Exception) {
                result.error("print_unavailable", "Android printing is unavailable.", null)
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "suffah/call_audio").setMethodCallHandler { call, result ->
            val uid = call.argument<String>("uid") ?: ""
            try {
                when (call.method) {
                    "channelId" -> result.success(ensureChannel(uid))
                    "callLockScreen" -> {
                        val enabled = call.argument<Boolean>("enabled") == true
                        if (enabled) {
                            activeCallSurface = true
                            launchHandler.removeCallbacks(launchTimeout)
                            callFlags(true)
                            removeCover()
                        } else closeCallSurface()
                        result.success(true)
                    }
                    "pendingCallPayload" -> result.success(lastCallPayload)
                    "callNotificationStatus" -> {
                        val manager = getSystemService(NotificationManager::class.java)
                        val channel = ensureChannel(uid)
                        val full = if (Build.VERSION.SDK_INT >= 34) manager.canUseFullScreenIntent() else true
                        val notifications = if (Build.VERSION.SDK_INT >= 24) manager.areNotificationsEnabled() else true
                        val importance = if (Build.VERSION.SDK_INT >= 26) manager.getNotificationChannel(channel)?.importance ?: 0 else 4
                        val channels = if (Build.VERSION.SDK_INT >= 26) {
                            listOf("school_messages_v3", "school_important_v1", "school_notices_v2", channel)
                                .distinct().associateWith { manager.getNotificationChannel(it)?.importance ?: -1 }
                        } else emptyMap<String, Int>()
                        val power = getSystemService(Context.POWER_SERVICE) as PowerManager
                        val batteryExempt = if (Build.VERSION.SDK_INT >= 23) power.isIgnoringBatteryOptimizations(packageName) else true
                        result.success(mapOf("fullScreen" to full, "notifications" to notifications,
                            "channelHigh" to (importance >= NotificationManager.IMPORTANCE_HIGH),
                            "callChannel" to channel, "channels" to channels, "batteryExempt" to batteryExempt, "sdk" to Build.VERSION.SDK_INT))
                    }
                    "chooseRingtone" -> {
                        if (pending != null) { result.error("busy", "Picker already open", null); return@setMethodCallHandler }
                        pending = result
                        pendingUid = uid
                        val intent = Intent(RingtoneManager.ACTION_RINGTONE_PICKER)
                            .putExtra(RingtoneManager.EXTRA_RINGTONE_TYPE, RingtoneManager.TYPE_RINGTONE)
                            .putExtra(RingtoneManager.EXTRA_RINGTONE_SHOW_DEFAULT, true)
                            .putExtra(RingtoneManager.EXTRA_RINGTONE_SHOW_SILENT, true)
                            .putExtra(RingtoneManager.EXTRA_RINGTONE_EXISTING_URI, ringtoneUri(uid))
                        try { startActivityForResult(intent, 711) } catch (e: Exception) { pending = null; result.error("picker", e.message, null) }
                    }
                    "ring" -> {
                        tone?.stop()
                        tone = ringtoneUri(uid)?.let { RingtoneManager.getRingtone(this, it) }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) tone?.isLooping = true
                        tone?.play()
                        result.success(true)
                    }
                    "stopRing" -> { tone?.stop(); tone = null; result.success(true) }
                    "startService" -> {
                        val intent = Intent(this, SchoolCallService::class.java)
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(intent) else startService(intent)
                        val handler = Handler(Looper.getMainLooper())
                        var attempts = 0
                        val verify = object : Runnable {
                            override fun run() {
                                if (SchoolCallService.active) result.success(true)
                                else if (++attempts >= 20) result.success(false)
                                else handler.postDelayed(this, 100)
                            }
                        }
                        handler.post(verify)
                    }
                    "stopService" -> { stopService(Intent(this, SchoolCallService::class.java)); result.success(true) }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) { result.error("call_audio", e.message, null) }
        }
    }
    @Deprecated("Android ringtone picker result")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 711) return
        val result = pending
        pending = null
        if (resultCode != Activity.RESULT_OK) { result?.success(false); return }
        @Suppress("DEPRECATION")
        val uri = data?.getParcelableExtra<Uri>(RingtoneManager.EXTRA_RINGTONE_PICKED_URI)
        val channel = "school_calls_" + System.currentTimeMillis()
        prefs.edit().putString("tone_$pendingUid", uri?.toString() ?: "silent")
            .putString("channel_$pendingUid", channel).apply()
        ensureChannel(pendingUid)
        result?.success(true)
    }
    override fun onDestroy() { launchHandler.removeCallbacksAndMessages(null); tone?.stop(); removeCover(); super.onDestroy() }
}
class SchoolCallService : Service() {
    companion object { @Volatile var active = false }
    private var wakeLock: PowerManager.WakeLock? = null
    override fun onBind(intent: Intent?): IBinder? = null
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            val channel = "school_call_active"
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(channel, "Active school calls", NotificationManager.IMPORTANCE_LOW).apply { setSound(null, null) })
            val open = PendingIntent.getActivity(this, 712,
                Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(this, channel) else Notification.Builder(this)
            val notification = builder.setContentTitle("School voice call")
                .setContentText("Call in progress — tap to return").setSmallIcon(android.R.drawable.sym_call_incoming)
                .setContentIntent(open).setOngoing(true).setCategory(Notification.CATEGORY_CALL).build()
            startForeground(712, notification)
            active = true
            if (wakeLock == null) wakeLock = (getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "suffah:office-call").apply { acquire(60 * 60 * 1000L) }
        } catch (_: Exception) { stopSelf() }
        return START_NOT_STICKY
    }
    override fun onDestroy() { active = false; wakeLock?.let { if (it.isHeld) it.release() }; wakeLock = null; super.onDestroy() }
}
