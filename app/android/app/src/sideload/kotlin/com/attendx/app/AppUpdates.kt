package com.attendx.app

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import javax.net.ssl.HttpsURLConnection

internal class AppUpdates(private val activity: Activity, private val channel: MethodChannel) {
    private val worker = Executors.newSingleThreadExecutor()
    private val busy = AtomicBoolean(false)
    private val cancelled = AtomicBoolean(false)
    private val directory = File(activity.cacheDir, "attendx-update")
    private val apk = File(directory, "release.apk")
    private var release: Release? = null
    private var ready: Release? = null
    private var closed = false

    private data class Release(val code: Long, val name: String, val size: Long, val hash: String, val parts: Int)

    fun attach() = channel.setMethodCallHandler { call, result ->
        when (call.method) {
            "check" -> run(result) {
                val baseUrl = updateBaseUrl() ?: return@run null
                val current = version(packageInfo())
                val document = request(baseUrl, "android/latest.json", 404) { input ->
                    JSONObject(readLimited(input, 4096).toString(Charsets.UTF_8))
                } ?: return@run null
                val candidate = readRelease(document)
                val found = candidate.takeIf { it.code > current }
                release = found
                if (ready != found || !apk.isFile) {
                    ready = null
                    apk.delete()
                }
                found?.let { mapOf("name" to it.name, "code" to it.code, "size" to it.size, "ready" to (ready == it)) }
            }
            "download" -> run(result) {
                val target = release ?: throw IOException("Missing update")
                download(target)
                null
            }
            "cancel" -> {
                cancelled.set(true)
                result.success(null)
            }
            "install" -> {
                if (busy.get() || ready == null || !apk.isFile) {
                    result.error("not_ready", "Download the update first.", null)
                } else {
                    try {
                        result.success(openInstaller())
                    } catch (_: Exception) {
                        result.error("installer", "Android could not open the installer.", null)
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    fun close() {
        closed = true
        cancelled.set(true)
        channel.setMethodCallHandler(null)
        worker.shutdownNow()
    }

    private fun run(result: MethodChannel.Result, operation: () -> Any?) {
        if (!busy.compareAndSet(false, true)) {
            result.error("busy", "An update check or download is already running.", null)
            return
        }
        cancelled.set(false)
        worker.execute {
            try {
                val value = operation()
                activity.runOnUiThread {
                    busy.set(false)
                    if (!closed) result.success(value)
                }
            } catch (error: Exception) {
                val code = when {
                    cancelled.get() -> "cancelled"
                    error is SecurityException -> "verification"
                    else -> "unavailable"
                }
                activity.runOnUiThread {
                    busy.set(false)
                    if (!closed) result.error(code, null, null)
                }
            }
        }
    }

    private fun readRelease(json: JSONObject): Release {
        val code = json.getLong("versionCode")
        val name = json.getString("versionName")
        val size = json.getLong("bytes")
        val hash = json.getString("sha256")
        val parts = json.getInt("parts")
        require(json.getInt("schema") == 1 && code in 1..Int.MAX_VALUE.toLong())
        require(Regex("[0-9][a-zA-Z0-9.+-]{0,31}").matches(name))
        require(size in 1..MAX_BYTES && parts in 1..100 && Regex("[0-9a-f]{64}").matches(hash))
        return Release(code, name, size, hash, parts)
    }

    private fun readLimited(input: InputStream, limit: Int): ByteArray {
        val bytes = ByteArray(limit + 1)
        val count = input.readNBytesCompat(bytes)
        if (count > limit) throw IOException("Update information is too large")
        return bytes.copyOf(count)
    }

    private fun InputStream.readNBytesCompat(bytes: ByteArray): Int {
        var length = 0
        while (length < bytes.size) {
            val count = read(bytes, length, bytes.size - length)
            if (count == -1) break
            length += count
        }
        return length
    }

    private fun <T> request(baseUrl: String, path: String, missing: Int? = null, body: (InputStream) -> T): T? {
        val connection = URL("$baseUrl/$path").openConnection() as HttpsURLConnection
        connection.instanceFollowRedirects = false
        connection.connectTimeout = 12_000
        connection.readTimeout = 18_000
        connection.useCaches = false
        connection.setRequestProperty("Accept-Encoding", "identity")
        try {
            val status = connection.responseCode
            if (status == missing) return null
            if (status != 200) throw IOException("Update request failed")
            return connection.inputStream.use(body)
        } finally {
            connection.disconnect()
        }
    }

    private fun download(target: Release) {
        val baseUrl = updateBaseUrl() ?: throw IOException("Updates are not configured")
        if (!directory.mkdirs() && !directory.isDirectory) throw IOException("No update cache")
        if (directory.usableSpace < target.size + 8_000_000L) throw IOException("Not enough storage")
        val temporary = File(directory, "pending.apk")
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(64 * 1024)
        var bytes = 0L
        var lastProgress = -1
        ready = null
        apk.delete()
        try {
            temporary.outputStream().buffered().use { output ->
                for (part in 1..target.parts) {
                    ensureActive()
                    request(baseUrl, "android/releases/${target.code}/chunk-$part.bin") { input ->
                        while (true) {
                            ensureActive()
                            val read = input.read(buffer)
                            if (read == -1) break
                            bytes += read
                            if (bytes > target.size) throw SecurityException("Unexpected length")
                            digest.update(buffer, 0, read)
                            output.write(buffer, 0, read)
                            val progress = ((bytes * 100) / target.size).toInt().coerceAtMost(99)
                            if (progress > lastProgress) {
                                lastProgress = progress
                                activity.runOnUiThread {
                                    if (!closed) channel.invokeMethod("progress", progress)
                                }
                            }
                        }
                    }
                }
            }
            ensureActive()
            val expected = target.hash.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
            if (bytes != target.size || !MessageDigest.isEqual(expected, digest.digest())) {
                throw SecurityException("Update verification failed")
            }
            val installed = packageInfo()
            val archive = activity.packageManager.getPackageArchiveInfo(temporary.absolutePath, signatureFlags())
            if (archive == null || archive.packageName != activity.packageName ||
                version(archive) != target.code || version(archive) <= version(installed)) {
                throw SecurityException("Wrong application or version")
            }
            val currentSigners = signatures(installed)
            if (currentSigners.isEmpty() || currentSigners != signatures(archive)) {
                throw SecurityException("Signing certificate mismatch")
            }
            if (!temporary.renameTo(apk)) throw IOException("Could not save update")
            ready = target
        } finally {
            temporary.delete()
        }
    }

    private fun ensureActive() {
        if (cancelled.get() || Thread.currentThread().isInterrupted) throw IOException("Download cancelled")
    }

    @Suppress("DEPRECATION")
    private fun updateBaseUrl(): String? {
        val info = activity.packageManager.getApplicationInfo(
            activity.packageName,
            PackageManager.GET_META_DATA,
        )
        val raw = info.metaData?.getString("attendx.update_base_url")?.trim().orEmpty()
        if (raw.isEmpty()) return null
        val parsed = Uri.parse(raw)
        if (!parsed.scheme.equals("https", ignoreCase = true) || parsed.host.isNullOrBlank()) {
            throw SecurityException("Invalid update server URL")
        }
        return raw.trimEnd('/')
    }

    @Suppress("DEPRECATION")
    private fun packageInfo(): PackageInfo =
        activity.packageManager.getPackageInfo(activity.packageName, signatureFlags())

    @Suppress("DEPRECATION")
    private fun signatureFlags() =
        if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES

    @Suppress("DEPRECATION")
    private fun signatures(info: PackageInfo): Set<String> =
        (if (Build.VERSION.SDK_INT >= 28) info.signingInfo?.apkContentsSigners else info.signatures)
            ?.map { it.toCharsString() }?.toSet().orEmpty()

    @Suppress("DEPRECATION")
    private fun version(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()

    private fun openInstaller(): String {
        if (Build.VERSION.SDK_INT >= 26 && !activity.packageManager.canRequestPackageInstalls()) {
            activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}")))
            return "permission"
        }
        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", apk)
        activity.startActivity(Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        })
        return "opened"
    }

    private companion object {
        const val MAX_BYTES = 150_000_000L
    }
}
