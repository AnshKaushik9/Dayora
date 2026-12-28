package com.dayora.app.update

import android.app.Activity
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.storage.StorageManager
import android.provider.Settings
import com.dayora.app.alarm.AlarmPlaybackService
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * The Android side of the updater: what is installed, whether a manifest and a package are
 * genuine, and the handover to Android's installer. Android always asks the person itself.
 */
internal class UpdateBridge(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "dayora/updates")
    private val worker = Executors.newSingleThreadExecutor()
    private val packages get() = activity.packageManager

    /** Downloads wait here. Not in a backup, and Android may clear it when storage runs out. */
    private val folder get() = File(activity.cacheDir, "updates")

    init {
        channel.setMethodCallHandler(::handle)
        InstallResult.listener = { code, confirm -> answer(code, confirm) }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        InstallResult.listener = null
        worker.shutdown()
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "info" -> {
                val own = packages.getPackageInfo(activity.packageName, 0)
                result.success(mapOf(
                    "versionName" to own.versionName.orEmpty(),
                    "versionCode" to code(own),
                    "sdk" to Build.VERSION.SDK_INT,
                    "downloads" to folder.absolutePath,
                    "records" to File(activity.noBackupFilesDir, "dayora/updates.json").absolutePath
                ))
            }
            "authentic" -> result.success(UpdateRules.authentic(
                call.argument("manifest")!!, call.argument("signature")!!, call.argument("key")!!
            ))
            "ringing" -> result.success(AlarmPlaybackService.active != null)
            "freeSpace" -> background(result) {
                folder.mkdirs()
                activity.getSystemService(StorageManager::class.java).run { getAllocatableBytes(getUuidForPath(folder)) }
            }
            "verify" -> background(result) { check(promise(call), null) }
            "install" -> background(result) { install(promise(call)) }
            "allowed" -> result.success(packages.canRequestPackageInstalls())
            "openPermission" -> result.success(try {
                activity.startActivity(Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}")
                ))
                true
            } catch (_: ActivityNotFoundException) { false } catch (_: SecurityException) { false })
            else -> result.notImplemented()
        }
    }

    private fun background(result: MethodChannel.Result, work: () -> Any?) = worker.execute {
        val done = runCatching(work)
        activity.runOnUiThread {
            done.fold(result::success) { result.error("update", it.javaClass.simpleName, null) }
        }
    }

    private fun promise(call: MethodCall) = Promise(
        call.argument<Number>("versionCode")!!.toLong(), call.argument<Number>("size")!!.toLong(),
        call.argument("sha256")!!
    )

    private fun file(promise: Promise) = File(folder, "${promise.versionCode}.apk")

    /** Null when the file is exactly the promised package and can replace this app. */
    private fun check(promise: Promise, copy: PackageInstaller.Session?): String? {
        val file = file(promise)
        if (!file.isFile) return "missing"
        // Checked while it is copied: what was verified is what Android receives.
        val (size, sum) = file.inputStream().use { from ->
            if (copy == null) UpdateRules.copy(from, null, promise.size)
            else copy.openWrite("Dayora", 0, promise.size).use { to ->
                UpdateRules.copy(from, to, promise.size).also { copy.fsync(to) }
            }
        }
        return UpdateRules.content(size, sum, promise) ?: UpdateRules.identity(
            packages.getPackageArchiveInfo(file.path, SIGNED)?.let { read ->
                Candidate(
                    read.packageName, code(read), read.applicationInfo?.minSdkVersion ?: Int.MAX_VALUE,
                    signers(read), history(read)
                )
            },
            promise, activity.packageName, code(packages.getPackageInfo(activity.packageName, 0)),
            Build.VERSION.SDK_INT, signers(packages.getPackageInfo(activity.packageName, SIGNED))
        )
    }

    /** Null once Android has the package and asks the person. Otherwise the reason. */
    private fun install(promise: Promise): String? {
        if (!packages.canRequestPackageInstalls()) return "permission"
        val installer = packages.packageInstaller
        // Only one attempt at a time. An earlier one may still wait for an answer.
        installer.mySessions.forEach { runCatching { installer.abandonSession(it.sessionId) } }
        val request = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(activity.packageName)
            setSize(promise.size)
            if (Build.VERSION.SDK_INT >= 31)
                setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_REQUIRED)
        }
        val id = installer.createSession(request)
        var handed = false
        try {
            installer.openSession(id).use { session ->
                check(promise, session)?.let { return it }
                // Android adds its answer to this intent, so it cannot be immutable. It names its receiver.
                val mutable = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
                session.commit(PendingIntent.getBroadcast(
                    activity, id, Intent(activity, InstallResult::class.java),
                    PendingIntent.FLAG_UPDATE_CURRENT or mutable
                ).intentSender)
                handed = true
            }
        } finally {
            if (!handed) runCatching { installer.abandonSession(id) }
        }
        return null
    }

    private fun answer(code: String?, confirm: Intent?) {
        if (confirm == null) return channel.invokeMethod("installed", code)
        try {
            activity.startActivity(confirm)
        } catch (_: ActivityNotFoundException) {
            channel.invokeMethod("installed", "blocked")
        }
    }

    @Suppress("DEPRECATION")
    private companion object {
        // Android 9 reads the certificates of a file only when the older flag is there as well.
        val SIGNED = PackageManager.GET_SIGNATURES or
            if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else 0

        fun code(info: PackageInfo) =
            if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()

        fun digest(signature: android.content.pm.Signature) =
            UpdateRules.copy(signature.toByteArray().inputStream(), null, Long.MAX_VALUE).second

        fun signers(info: PackageInfo): Set<String> {
            val current = if (Build.VERSION.SDK_INT >= 28) info.signingInfo?.apkContentsSigners else null
            return (current ?: info.signatures).orEmpty().map(::digest).toSet()
        }

        fun history(info: PackageInfo): Set<String> =
            if (Build.VERSION.SDK_INT < 28 || info.signingInfo?.hasMultipleSigners() != false) emptySet()
            else info.signingInfo?.signingCertificateHistory.orEmpty().map(::digest).toSet()
    }
}

/** Receives Android's answer to an installation. After a success the new version starts instead. */
class InstallResult : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        @Suppress("DEPRECATION")
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION)
            listener?.invoke(null, intent.getParcelableExtra(Intent.EXTRA_INTENT))
        else listener?.invoke(reason(status), null)
    }

    internal companion object {
        /** Only while the app is open: nobody is asked to install anything from the background. */
        var listener: ((String?, Intent?) -> Unit)? = null

        fun reason(status: Int) = when (status) {
            PackageInstaller.STATUS_SUCCESS -> "success"
            PackageInstaller.STATUS_FAILURE_ABORTED -> "cancelled"
            PackageInstaller.STATUS_FAILURE_STORAGE -> "storage"
            PackageInstaller.STATUS_FAILURE_BLOCKED -> "blocked"
            PackageInstaller.STATUS_FAILURE_CONFLICT -> "certificate"
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> "android"
            PackageInstaller.STATUS_FAILURE_INVALID -> "unreadable"
            else -> "failed"
        }
    }
}
