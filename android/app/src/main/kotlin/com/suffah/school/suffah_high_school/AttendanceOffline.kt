package com.suffah.school.suffah_high_school

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import androidx.work.*
import com.google.android.gms.tasks.Tasks
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.FirebaseFirestoreException
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.SetOptions
import com.google.firebase.firestore.Source
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Private, encrypted, account-scoped attendance data. No auth tokens stored. */
internal object AttendanceOffline {
    private const val alias = "suffah_attendance_v1"
    val uploadLock = Any()
    private val idPattern = Regex("^[A-Za-z0-9_-]{1,128}$")
    fun validId(value: String) = idPattern.matches(value)
    // Assessment titles can form document IDs with spaces or Unicode.
    fun validDocumentId(value: String) = value.isNotBlank() && value != "." && value != ".." &&
        !value.contains('/') && !value.contains('\u0000') && value.toByteArray(Charsets.UTF_8).size <= 1500
    private fun dir(context: Context, uid: String): File {
        require(validId(uid))
        return File(context.noBackupFilesDir, "attendance_v1/$uid").apply { mkdirs() }
    }
    @Synchronized private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    private fun file(context: Context, uid: String, name: String): File {
        val storedName = if (validId(name)) name else {
            // Keep historical attendance cache names unchanged; hash longer
            // and Unicode academic cache names rather than using them as paths.
            require(name.startsWith("cache_") && name.length <= 2048)
            "cache_hash_" + MessageDigest.getInstance("SHA-256")
                .digest(name.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it.toInt() and 255) }
        }
        return File(dir(context, uid), "$storedName.bin")
    }
    @Synchronized fun write(context: Context, uid: String, name: String, value: JSONObject) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        cipher.updateAAD("$uid/$name".toByteArray())
        val data = cipher.doFinal(value.toString().toByteArray(Charsets.UTF_8))
        val atomic = AtomicFile(file(context, uid, name))
        val out = atomic.startWrite()
        try {
            out.write(cipher.iv.size)
            out.write(cipher.iv)
            out.write(data)
            atomic.finishWrite(out)
        } catch (e: Exception) { atomic.failWrite(out); throw e }
    }
    @Synchronized fun read(context: Context, uid: String, name: String): JSONObject? {
        val f = file(context, uid, name)
        if (!f.exists() && !File(f.path + ".bak").exists()) return null
        val bytes = AtomicFile(f).readFully()
        val n = bytes[0].toInt() and 255
        require(n == 12 && bytes.size > n + 1)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes.copyOfRange(1, n + 1)))
        cipher.updateAAD("$uid/$name".toByteArray())
        return JSONObject(String(cipher.doFinal(bytes.copyOfRange(n + 1, bytes.size)), Charsets.UTF_8))
    }
    // General school downloads are separate from teacher rosters and outbox jobs.
    @Synchronized fun clearSchoolDownloads(context: Context, uid: String) {
        dir(context, uid).listFiles()?.filter { it.name.startsWith("cache_sync_") }?.forEach { it.delete() }
    }
    @Synchronized fun schoolDownloadBytes(context: Context, uid: String): Long =
        dir(context, uid).listFiles()?.filter { it.name.startsWith("cache_sync_") }?.sumOf { it.length() } ?: 0L
    @Synchronized fun schoolDownloadFileSizes(context: Context, uid: String): Map<String, Long> =
        dir(context, uid).listFiles()?.filter { it.isFile && it.name.startsWith("cache_sync_") }
            ?.associate { it.name to it.length() } ?: emptyMap()

    @Synchronized fun offlineStorageUsage(context: Context, uid: String): Map<String, Long> {
        val files = dir(context, uid).listFiles()?.filter { it.isFile } ?: emptyList()
        return mapOf(
            "teacherCacheBytes" to files.filter { it.name.startsWith("cache_") && !it.name.startsWith("cache_sync_") }.sumOf { it.length() },
            "outboxBytes" to files.filter { it.name.startsWith("job_") }.sumOf { it.length() }
        )
    }

    // Read-only diagnostics: unlike the existing pending method, this does
    // not schedule jobs. A damaged encrypted job remains on disk for review.
    fun uploadDiagnostics(context: Context, uid: String): org.json.JSONArray {
        require(FirebaseAuth.getInstance().currentUser?.uid == uid)
        val output = org.json.JSONArray()
        for (name in jobs(context, uid)) {
            if (FirebaseAuth.getInstance().currentUser?.uid != uid) error("Account changed")
            try {
                val data = read(context, uid, name) ?: continue
                data.put("jobId", name).put("retryable", canRetryRejected(data))
                output.put(data)
            } catch (_: Exception) {
                output.put(JSONObject().put("jobId", name).put("state", "unreadable")
                    .put("error", "Encrypted upload cannot be read. Keep application data; contact support.")
                    .put("retryable", false))
            }
        }
        return output
    }

    private fun canRetryRejected(data: JSONObject): Boolean {
        if (data.optString("state") != "blocked") return false
        if (data.optString("kind", "attendance") !in listOf("attendance", "exam", "classwork")) return false
        val reason = data.optString("error")
        return reason == "Server rejected upload: PERMISSION_DENIED. Review with the school." ||
            reason == "Server rejected attendance; review with the school"
    }

    // Retry an individual job only when the server explicitly rejected its
    // permission check. Genuine conflicts, changed assignments, invalid
    // arguments and unreadable files are never silently overridden.
    fun retryOne(context: Context, uid: String, name: String): Int = synchronized(uploadLock) {
        require(FirebaseAuth.getInstance().currentUser?.uid == uid && validId(name) && name.startsWith("job_"))
        val data = read(context, uid, name) ?: return@synchronized 0
        if (!canRetryRejected(data)) return@synchronized 0
        val count = data.getJSONObject("marks").length()
        if (count == 0) return@synchronized 0
        data.put("state", "pending").remove("error")
        write(context, uid, name, data)
        // The rejected worker may be finishing; replace only this blocked
        // job's obsolete work request, never a normal active upload.
        schedule(context, uid, name, replace = true).result.get(15, TimeUnit.SECONDS)
        count
    }

    private fun isAttendanceConflict(data: JSONObject): Boolean =
        data.optString("kind", "attendance") == "attendance" &&
        data.optString("state") == "blocked" &&
        data.optString("error") == "Existing marks differ; contact the school to review"

    // Re-run the create-only worker: a still-different record remains blocked.
    fun recheckConflict(context: Context, uid: String, name: String): Int = synchronized(uploadLock) {
        require(FirebaseAuth.getInstance().currentUser?.uid == uid && validId(name) && name.startsWith("job_"))
        val data = read(context, uid, name) ?: return@synchronized 0
        if (!isAttendanceConflict(data)) return@synchronized 0
        val count = data.getJSONObject("marks").length()
        if (count == 0) return@synchronized 0
        data.put("state", "pending").remove("error")
        write(context, uid, name, data)
        schedule(context, uid, name, replace = true).result.get(15, TimeUnit.SECONDS)
        count
    }

    // Explicit teacher choice to retain a verified server value. No Firestore
    // writes. Compare the displayed proposal and server value again before
    // removing exactly one conflicting local entry.
    fun keepServerAttendance(context: Context, uid: String, name: String, student: String,
        expectedLocal: String, expectedServer: String): Boolean = synchronized(uploadLock) {
        val auth = FirebaseAuth.getInstance()
        require(auth.currentUser?.uid == uid && validId(name) && name.startsWith("job_") && validId(student))
        val data = read(context, uid, name) ?: return@synchronized false
        if (!isAttendanceConflict(data)) return@synchronized false
        val marks = data.getJSONObject("marks")
        if (!marks.has(student) || marks.optString(student) != expectedLocal) return@synchronized false
        val classId = data.getString("classId")
        val date = data.getString("date")
        require(validId(classId) && Regex("^\\d{4}-\\d{2}-\\d{2}$").matches(date))
        val dayId = classId + "_" + date.replace("-", "")
        val ref = FirebaseFirestore.getInstance().collection("attendance_days").document(dayId)
            .collection("marks").document(student)
        val server = Tasks.await(ref.get(Source.SERVER), 30, TimeUnit.SECONDS)
        if (auth.currentUser?.uid != uid || !server.exists() ||
            server.getString("classId") != classId || server.getString("date") != date ||
            server.getString("studentId") != student || server.getString("status") != expectedServer ||
            expectedServer !in listOf("present","absent","late","leave","unmarked")) return@synchronized false
        val cacheName = "cache_marks_" + dayId
        val cached = read(context, uid, cacheName) ?: JSONObject().put("marks", JSONObject())
        val cacheMarks = cached.optJSONObject("marks") ?: JSONObject()
        cacheMarks.put(student, expectedServer)
        cached.put("marks", cacheMarks).put("savedAt", System.currentTimeMillis())
        write(context, uid, cacheName, cached)
        marks.remove(student)
        if (marks.length() == 0) remove(context, uid, name) else write(context, uid, name, data)
        true
    }

    // Explicit acknowledgement of one blocked score. Re-read the authoritative
    // value and retain the local proposal if the server changed or is inaccessible.
    // This method never creates or updates a Firestore document.
    fun keepServerScore(context: Context, uid: String, name: String, student: String,
        expectedLocal: Double, expectedServer: Double): Boolean = synchronized(uploadLock) {
        val auth = FirebaseAuth.getInstance()
        require(auth.currentUser?.uid == uid && validId(name) && name.startsWith("job_") && validId(student))
        require(expectedLocal.isFinite() && expectedServer.isFinite())
        val data = read(context, uid, name) ?: return@synchronized false
        val kind = data.optString("kind")
        if (kind !in listOf("exam","classwork") || data.optString("state") != "blocked" ||
            data.optString("error") != "Existing score, assignment or assessment status changed") return@synchronized false
        val marks = data.getJSONObject("marks")
        if (!marks.has(student) || marks.getDouble(student) != expectedLocal) return@synchronized false
        val id = data.getString("assessmentId")
        val classId = data.getString("classId")
        require(validDocumentId(id) && validId(classId))
        val isExam = kind == "exam"
        val source = FirebaseFirestore.getInstance().collection(if (isExam) "examinations" else "classwork").document(id)
        val parent = Tasks.await(source.get(Source.SERVER), 30, TimeUnit.SECONDS)
        val mark = Tasks.await(source.collection(if (isExam) "marks" else "grade_scores").document(student).get(Source.SERVER), 30, TimeUnit.SECONDS)
        val maximum = (if (isExam) parent.get("maxMarks") else mark.get("maximum")) as? Number
        if (auth.currentUser?.uid != uid || !parent.exists() || !mark.exists() ||
            parent.getString("classId") != classId || mark.getString("classId") != classId ||
            mark.getString("studentId") != student || (mark.get("score") as? Number)?.toDouble() != expectedServer ||
            maximum == null || !maximum.toDouble().isFinite() || maximum.toDouble() <= 0 ||
            expectedServer !in 0.0..maximum.toDouble()) return@synchronized false
        rememberAcademic(context, uid, kind, id, student, expectedServer, maximum.toDouble())
        marks.remove(student)
        if (marks.length() == 0) remove(context, uid, name) else write(context, uid, name, data)
        true
    }

    @Synchronized fun removeSchoolDownload(context: Context, uid: String, name: String) {
        require(name.startsWith("cache_sync_") && validId(name))
        remove(context, uid, name)
    }
    /** Discard read-only snapshots, but never silently delete unsent marks. */
    @Synchronized fun clearReadCache(context: Context, uid: String) {
        dir(context, uid).listFiles()?.filter { it.name.startsWith("cache_") && !it.name.startsWith("cache_sync_") }?.forEach { it.delete() }
        WorkManager.getInstance(context).cancelAllWorkByTag("attendance_$uid")
    }
    fun jobs(context: Context, uid: String): List<String> =
        dir(context, uid).listFiles()?.filter { it.name.startsWith("job_") &&
            (it.name.endsWith(".bin") || it.name.endsWith(".bin.bak")) }
            ?.map { it.name.removeSuffix(".bak").removeSuffix(".bin") }?.distinct()?.sorted() ?: emptyList()
    @Synchronized fun remove(context: Context, uid: String, name: String) {
        AtomicFile(file(context, uid, name)).delete()
    }
    // Explicit retry only for attendance uploads rejected by the server.
    // Preserve genuine conflicts and permission/assignment changes for review.
    fun retryRejected(context: Context, uid: String): Int = synchronized(uploadLock) {
        require(FirebaseAuth.getInstance().currentUser?.uid == uid)
        var count = 0
        for (name in jobs(context, uid)) {
            val data = read(context, uid, name) ?: continue
            if (data.optString("kind", "attendance") != "attendance" ||
                data.optString("state") != "blocked") continue
            val reason = data.optString("error")
            if (!reason.contains("PERMISSION_DENIED") && reason != "Server rejected attendance; review with the school") continue
            data.put("state", "pending").remove("error")
            write(context, uid, name, data)
            schedule(context, uid, name, replace = true)
            count += data.getJSONObject("marks").length()
        }
        count
    }
    fun schedule(context: Context, uid: String, name: String, replace: Boolean = false): Operation {
        val request = OneTimeWorkRequestBuilder<AttendanceUploadWorker>()
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .setInputData(workDataOf("uid" to uid, "name" to name))
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
            .addTag("attendance_$uid").build()
        return WorkManager.getInstance(context).enqueueUniqueWork("attendance_$uid-$name", if (replace) ExistingWorkPolicy.REPLACE else ExistingWorkPolicy.KEEP, request)
    }
    @Synchronized fun rememberAcademic(context: Context, uid: String, kind: String, id: String,
        student: String, score: Double, maximum: Double) {
        val key = "cache_grade_${kind}_$id"
        val cached = read(context, uid, key) ?: JSONObject()
        val scores = cached.optJSONObject("scores") ?: JSONObject()
        scores.put(student, JSONObject().put("score", score).put("maximum", maximum))
        cached.put("scores", scores).put("maximum", maximum)
        if (kind == "classwork") cached.put("configured", true)
        cached.put("savedAt", System.currentTimeMillis())
        write(context, uid, key, cached)
    }
    fun enqueue(context: Context, uid: String, data: JSONObject): String {
        require(FirebaseAuth.getInstance().currentUser?.uid == uid)
        val classId = data.getString("classId")
        val kind = data.optString("kind", "attendance")
        require(validId(classId))
        val marks = data.getJSONObject("marks")
        require(marks.length() in 1..1000)
        if (kind == "attendance") {
            require(Regex("^\\d{4}-\\d{2}-\\d{2}$").matches(data.getString("date")))
            marks.keys().forEach { require(validId(it) && marks.getString(it) in listOf("present","absent","late","leave")) }
        } else {
            require(kind in listOf("exam","classwork") && validDocumentId(data.getString("assessmentId")))
            val maximum = data.getDouble("maximum")
            require(maximum.isFinite() && maximum > 0 && (kind != "classwork" || maximum <= 1000))
            marks.keys().forEach {
                val score = marks.getDouble(it)
                require(validId(it) && score.isFinite() && score >= 0 && score <= maximum)
            }
        }
        val name = "job_" + UUID.randomUUID().toString()
        data.put("state", "pending")
        data.put("createdAt", System.currentTimeMillis())
        write(context, uid, name, data)
        // Acknowledge only after WorkManager has durably accepted the job.
        schedule(context, uid, name).result.get(15, TimeUnit.SECONDS)
        return name
    }
}

/** WorkManager persists jobs across ordinary app closure and process death.
 * Firestore rules remain the final authority; rejected records stay on device. */
class AttendanceUploadWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result = synchronized(AttendanceOffline.uploadLock) { upload() }
    private fun upload(): Result {
        val uid = inputData.getString("uid") ?: return Result.failure()
        val name = inputData.getString("name") ?: return Result.failure()
        if (!AttendanceOffline.validId(uid) || !AttendanceOffline.validId(name)) return Result.failure()
        val auth = FirebaseAuth.getInstance()
        if (auth.currentUser?.uid != uid) return Result.failure()
        val data = try { AttendanceOffline.read(applicationContext, uid, name) } catch (_: Exception) { return Result.failure() }
            ?: return Result.success()
        if (data.optString("state") == "blocked") return Result.failure()
        try {
            val db = FirebaseFirestore.getInstance()
            val account = Tasks.await(db.collection("users").document(uid).get(Source.SERVER), 30, TimeUnit.SECONDS)
            val kind = data.optString("kind", "attendance")
            if (kind == "exam" || kind == "classwork") {
                val permission = if (kind == "exam") "teacher_academics" else "teacher_classwork"
                if (account.getBoolean("active") != true || account.getBoolean("removed") == true ||
                    account.getString("role") != "teacher" ||
                    (account.get("permissions") as? Map<*, *>)?.get(permission) == false) {
                    return block(uid, name, data, "Academic permission unavailable")
                }
                return uploadAcademic(db, auth, uid, name, data, kind, account.getString("staffId") ?: "")
            }
            if (account.getBoolean("active") != true || account.getBoolean("removed") == true ||
                account.getString("role") != "teacher" ||
                (account.get("permissions") as? Map<*, *>)?.get("teacher_attendance") == false) {
                data.put("state", "blocked").put("error", "Attendance permission unavailable")
                AttendanceOffline.write(applicationContext, uid, name, data)
                return Result.failure()
            }
            val classId = data.getString("classId")
            val date = data.getString("date")
            val staffId = account.getString("staffId") ?: ""
            require(AttendanceOffline.validId(staffId))
            val link = Tasks.await(db.collection("attendance_teacher_links").document(staffId).get(Source.SERVER), 30, TimeUnit.SECONDS)
            if (link.getBoolean("active") != true || link.getString("classId") != classId || link.getString("staffId") != staffId) {
                data.put("state", "blocked").put("error", "Attendance class assignment changed")
                AttendanceOffline.write(applicationContext, uid, name, data)
                return Result.failure()
            }
            val day = db.collection("attendance_days").document(classId + "_" + date.replace("-", ""))
            val marks = data.getJSONObject("marks")
            // Read only queued student marks. A transaction checks existence and
            // creates the mark plus parent projection atomically, even if a
            // concurrent teacher or administrator writes between attempts.
            val remaining = marks.keys().asSequence().toList()
            var conflicts = false
            for (student in remaining) {
                if (isStopped || auth.currentUser?.uid != uid) return Result.retry()
                val status = marks.getString(student)
                val ref = day.collection("marks").document(student)
                val accepted = Tasks.await(db.runTransaction { tx ->
                    if (auth.currentUser?.uid != uid || isStopped) throw IllegalStateException("Account changed")
                    val old = tx.get(ref)
                    if (old.exists()) {
                        return@runTransaction old.getString("status") == status &&
                            old.getString("classId") == classId && old.getString("date") == date
                    }
                    tx.set(day, mapOf("classId" to classId, "date" to date,
                        "lastEditedAt" to FieldValue.serverTimestamp(), "lastEditedBy" to uid), SetOptions.merge())
                    tx.set(ref, mapOf("studentId" to student,
                        "classId" to classId, "date" to date, "status" to status,
                        "updatedBy" to uid, "updatedAt" to FieldValue.serverTimestamp()))
                    tx.set(db.collection("parent_attendance").document(student).collection("days").document(day.id),
                        mapOf("studentId" to student, "classId" to classId, "date" to date, "status" to status))
                    true
                }, 45, TimeUnit.SECONDS)
                if (!accepted) {
                    conflicts = true
                    continue
                }
                // Retain a confirmed local copy even if the device goes offline
                // immediately after the outbox entry is removed.
                if (isStopped || auth.currentUser?.uid != uid) return Result.retry()
                val cacheName = "cache_marks_" + day.id
                val cached = AttendanceOffline.read(applicationContext, uid, cacheName)
                    ?: JSONObject().put("marks", JSONObject())
                cached.getJSONObject("marks").put(student, status)
                cached.put("savedAt", System.currentTimeMillis())
                AttendanceOffline.write(applicationContext, uid, cacheName, cached)
                marks.remove(student)
                AttendanceOffline.write(applicationContext, uid, name, data)
            }
            if (conflicts) {
                data.put("state", "blocked").put("error", "Existing marks differ; contact the school to review")
                AttendanceOffline.write(applicationContext, uid, name, data)
                return Result.failure()
            }
            AttendanceOffline.remove(applicationContext, uid, name)
            return Result.success()
        } catch (e: Exception) {
            val cause = e.cause ?: e
            if (cause is FirebaseFirestoreException && cause.code in listOf(
                FirebaseFirestoreException.Code.PERMISSION_DENIED, FirebaseFirestoreException.Code.INVALID_ARGUMENT,
                FirebaseFirestoreException.Code.FAILED_PRECONDITION)) {
                data.put("state", "blocked").put("error", "Server rejected upload: ${cause.code.name}. Review with the school.")
                try { AttendanceOffline.write(applicationContext, uid, name, data) } catch (_: Exception) {}
                return Result.failure()
            }
            return Result.retry()
        }
    }
    private fun block(uid: String, name: String, data: JSONObject, reason: String): Result {
        data.put("state", "blocked").put("error", reason)
        AttendanceOffline.write(applicationContext, uid, name, data)
        return Result.failure()
    }

    /** New scores only; corrections and final submission remain online.
     * Each transaction rechecks the current assessment and existing score.
     * Firestore rules verify the current subject assignment and student. */
    private fun uploadAcademic(db: FirebaseFirestore, auth: FirebaseAuth, uid: String,
        name: String, data: JSONObject, kind: String, staffId: String): Result {
        val id = data.getString("assessmentId")
        val classId = data.getString("classId")
        val maximum = data.getDouble("maximum")
        require(AttendanceOffline.validId(staffId) && AttendanceOffline.validDocumentId(id) &&
            AttendanceOffline.validId(classId) && maximum.isFinite() && maximum > 0)
        val isExam = kind == "exam"
        val source = db.collection(if (isExam) "examinations" else "classwork").document(id)
        val config = source.collection("grade_settings").document("current")
        val marks = data.getJSONObject("marks")
        val scoreCollection = source.collection(if (isExam) "marks" else "grade_scores")
        var conflicts = false
        if (!isExam) {
            val configured = Tasks.await(db.runTransaction { tx ->
                val work = tx.get(source)
                val old = tx.get(config)
                if (work.getBoolean("active") != true || work.getString("staffId") != staffId ||
                    work.getString("classId") != classId || auth.currentUser?.uid != uid) return@runTransaction false
                if (old.exists()) {
                    if ((old.get("maximum") as? Number)?.toDouble() != maximum) return@runTransaction false
                } else {
                    tx.set(config, mapOf("maximum" to maximum, "recordedBy" to uid,
                        "recordedAt" to FieldValue.serverTimestamp()))
                }
                true
            }, 45, TimeUnit.SECONDS)
            if (!configured) return block(uid, name, data, "Activity assignment or maximum marks changed")
        }
        for (student in marks.keys().asSequence().toList()) {
            if (isStopped || auth.currentUser?.uid != uid) return Result.retry()
            val score = marks.getDouble(student)
            require(AttendanceOffline.validId(student) && score.isFinite() && score in 0.0..maximum)
            val mark = scoreCollection.document(student)
            val accepted = Tasks.await(db.runTransaction { tx ->
                val paper = tx.get(source)
                val old = tx.get(mark)
                if (paper.getBoolean("active") != true || paper.getString("staffId") != staffId ||
                    paper.getString("classId") != classId || auth.currentUser?.uid != uid) return@runTransaction false
                if (isExam && ((paper.getString("resultStatus") ?: "draft") != "draft" ||
                    (paper.get("maxMarks") as? Number)?.toDouble() != maximum)) return@runTransaction false
                if (old.exists()) {
                    return@runTransaction (old.get("score") as? Number)?.toDouble() == score &&
                        (isExam || (old.get("maximum") as? Number)?.toDouble() == maximum)
                }
                if (isExam) {
                    tx.set(mark, mapOf("examId" to id, "studentId" to student, "classId" to classId,
                        "score" to score, "teacherUid" to uid, "updatedAt" to FieldValue.serverTimestamp()))
                    if (!paper.getString("cycleId").isNullOrEmpty()) {
                        tx.update(source, mapOf("markedStudentIds" to FieldValue.arrayUnion(student),
                            "lastMarkedStudentId" to student, "updatedAt" to FieldValue.serverTimestamp()))
                    }
                } else {
                    tx.set(mark, mapOf("studentId" to student, "classId" to classId,
                        "score" to score, "maximum" to maximum, "recordedBy" to uid,
                        "recordedAt" to FieldValue.serverTimestamp()))
                }
                true
            }, 45, TimeUnit.SECONDS)
            if (!accepted) {
                conflicts = true
                continue
            }
            if (isStopped || auth.currentUser?.uid != uid) return Result.retry()
            AttendanceOffline.rememberAcademic(applicationContext, uid, kind, id, student, score, maximum)
            marks.remove(student)
            AttendanceOffline.write(applicationContext, uid, name, data)
        }
        if (conflicts) return block(uid, name, data, "Existing score, assignment or assessment status changed")
        AttendanceOffline.remove(applicationContext, uid, name)
        return Result.success()
    }

}
