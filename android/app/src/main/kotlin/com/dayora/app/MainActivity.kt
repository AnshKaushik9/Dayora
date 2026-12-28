package com.dayora.app

import android.app.Activity
import android.app.AlarmManager
import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.content.res.Resources
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.provider.Settings
import com.dayora.app.alarm.AlarmBridge
import com.dayora.app.alarm.ScheduleBridge
import com.dayora.app.update.UpdateBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID

class MainActivity : FlutterActivity() {
    private var schedules: ScheduleBridge? = null
    private var bridge: AlarmBridge? = null
    private var updates: UpdateBridge? = null
    private var exportPicker: MethodChannel.Result? = null
    private var imagePicker: MethodChannel.Result? = null
    private var savedExport: Uri? = null
    private var exportDestination: Uri? = null
    private var storagePaths: MethodChannel? = null

    /** The name of the theme last used on this device. No account data, and no backup. */
    private val lastTheme get() = File(noBackupFilesDir, "dayora/appearance")

    /** Handed over at the start, so the first frame does not wait for it. */
    override fun getDartEntrypointArgs(): List<String> =
        listOfNotNull(runCatching { lastTheme.readText() }.getOrNull())

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        schedules = ScheduleBridge(this, engine.dartExecutor.binaryMessenger)
        updates = UpdateBridge(this, engine.dartExecutor.binaryMessenger)
        storagePaths = MethodChannel(engine.dartExecutor.binaryMessenger, "dayora/private_storage")
        storagePaths?.setMethodCallHandler { call, result ->
            when (call.method) {
                "chooseExportFile" -> chooseExportFile(call.argument("format"), result)
                "writeExportFile" -> {
                    val uri = exportDestination
                    val bytes = call.argument<ByteArray>("bytes")
                    exportDestination = null
                    if (uri == null || bytes == null) {
                        result.error("export_destination", "Choose a destination again", null)
                    } else {
                        Thread {
                            val saved = runCatching {
                                requireNotNull(contentResolver.openOutputStream(uri, "wt"))
                                    .use { it.write(bytes) }
                            }.isSuccess
                            runOnUiThread {
                                if (saved) { savedExport = uri; result.success(null) }
                                else result.error("export_write", "Could not save the export", null)
                            }
                        }.start()
                    }
                }
                "shareSavedExport" -> {
                    val uri = savedExport
                    savedExport = null
                    if (uri == null || uri.scheme != "content") {
                        result.error("share_uri", "File unavailable", null)
                    } else {
                        val send = Intent(Intent.ACTION_SEND)
                            .setType(if (call.argument<String>("format") == "json") "application/json" else "text/markdown")
                            .putExtra(Intent.EXTRA_STREAM, uri)
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        try {
                            startActivity(Intent.createChooser(send, "Share Dayora export"))
                            result.success(null)
                        } catch (_: RuntimeException) {
                            result.error("share_failed", "Sharing unavailable", null)
                        }
                    }
                }
                "shareText" -> {
                    val send = Intent(Intent.ACTION_SEND)
                        .setType("text/plain")
                        .putExtra(Intent.EXTRA_TEXT, call.argument<String>("text"))
                    call.argument<String>("title")?.let { send.putExtra(Intent.EXTRA_SUBJECT, it) }
                    try {
                        startActivity(Intent.createChooser(send, null))
                        result.success(null)
                    } catch (_: RuntimeException) {
                        result.error("share_failed", "Sharing unavailable", null)
                    }
                }
                "forgetExportFile" -> {
                    savedExport = null
                    exportDestination = null
                    result.success(null)
                }
                "pickImages" -> chooseImages(result)
                "noBackupDir" -> result.success(noBackupFilesDir.absolutePath)
                "deviceInfo" -> result.success(deviceInfo(call.arguments as? String))
                "countryName" -> result.success(DeviceInfo.country(call.arguments as? String))
                "launchTheme" -> {
                    runCatching {
                        lastTheme.parentFile?.mkdirs()
                        lastTheme.writeText(call.arguments as String)
                    }
                    // Kept by Android for the next launches. Null follows the system again.
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
                        splashScreen.setSplashScreenTheme(when (call.arguments) {
                            "light" -> R.style.LaunchLight
                            "dark" -> R.style.LaunchDark
                            "pink" -> R.style.LaunchPink
                            "lemon" -> R.style.LaunchLemon
                            "indigo" -> R.style.LaunchIndigo
                            else -> Resources.ID_NULL
                        })
                    result.success(null)
                }
                "onboardingPermissions" -> result.success(onboardingPermissions())
                "openOnboardingPermission" -> result.success(openOnboardingPermission(call.argument("permission")))
                else -> result.notImplemented()
            }
        }
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0)
            bridge = AlarmBridge(this, engine.dartExecutor.binaryMessenger)
    }

    override fun onResume() {
        super.onResume()
        bridge?.resume()
    }

    override fun onPause() {
        schedules?.stopPreview()
        super.onPause()
    }

    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        bridge?.dispose()
        bridge = null
        schedules?.dispose()
        schedules = null
        updates?.dispose()
        updates = null
        storagePaths?.setMethodCallHandler(null)
        storagePaths = null
        exportPicker?.success(false)
        exportPicker = null
        imagePicker?.success(emptyList<String>())
        imagePicker = null
        exportDestination = null
        super.cleanUpFlutterEngine(engine)
    }

    private fun chooseExportFile(format: String?, result: MethodChannel.Result) {
        if (exportPicker != null || format !in setOf("json", "markdown")) {
            result.error("export_format", "Export destination unavailable", null)
            return
        }
        savedExport = null
        exportDestination = null
        val json = format == "json"
        val request = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(if (json) "application/json" else "text/markdown")
            .putExtra(Intent.EXTRA_TITLE, if (json) "dayora-export.json" else "dayora-export.md")
        exportPicker = result
        try {
            startActivityForResult(request, EXPORT_REQUEST)
        } catch (_: ActivityNotFoundException) {
            exportPicker = null
            result.error("export_picker", "No file picker available", null)
        }
    }

    /** Android photo picker, or the document picker before Android 13. No storage permission is needed. */
    private fun chooseImages(result: MethodChannel.Result) {
        if (imagePicker != null) {
            result.error("image_picker", "Picker already open", null)
            return
        }
        val request = if (Build.VERSION.SDK_INT >= 33)
            Intent(MediaStore.ACTION_PICK_IMAGES).setType("image/*")
                .putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, MAX_IMAGES)
        else Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
            .setType("image/*").putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        imagePicker = result
        try {
            startActivityForResult(request, IMAGE_REQUEST)
        } catch (_: ActivityNotFoundException) {
            imagePicker = null
            result.error("image_picker", "No picture picker available", null)
        }
    }

    private fun copyImages(data: Intent?) {
        val clip = data?.clipData
        val chosen = if (clip != null) (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
            else listOfNotNull(data?.data)
        val folder = File(cacheDir, "picked").apply { mkdirs() }
        Thread {
            val copies = mutableListOf<File>()
            val saved = runCatching {
                chosen.take(MAX_IMAGES).forEach { uri ->
                    require(uri.scheme == "content")
                    val type = when (contentResolver.getType(uri)) {
                        "image/jpeg" -> "jpg"; "image/png" -> "png"
                        "image/webp" -> "webp"; "image/gif" -> "gif"; else -> "img"
                    }
                    val copy = File(folder, "${UUID.randomUUID()}.$type").also { copies += it }
                    requireNotNull(contentResolver.openInputStream(uri)).use { from ->
                        copy.outputStream().use { to ->
                            val buffer = ByteArray(64 * 1024)
                            var total = 0L
                            while (true) {
                                val read = from.read(buffer)
                                if (read < 0) break
                                total += read
                                require(total <= MAX_IMAGE_BYTES)
                                to.write(buffer, 0, read)
                            }
                        }
                    }
                }
            }.isSuccess
            runOnUiThread {
                val answer = imagePicker
                imagePicker = null
                if (!saved || answer == null) copies.forEach { it.delete() }
                if (saved) answer?.success(copies.map { it.absolutePath })
                else answer?.error("image_copy", "Could not read the picture", null)
            }
        }.start()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == IMAGE_REQUEST) {
            copyImages(if (resultCode == Activity.RESULT_OK) data else null)
            return
        }
        if (requestCode != EXPORT_REQUEST) return
        exportDestination = if (resultCode == Activity.RESULT_OK) data?.data else null
        exportPicker?.success(exportDestination != null)
        exportPicker = null
    }

    /** Shown in the list of active sessions. Model and versions only, no identifiers or owner name. */
    private fun deviceInfo(account: String?): Map<String, String?> {
        val model = DeviceInfo.model(Build.MANUFACTURER, Build.MODEL)
        return mapOf(
            "name" to model,
            "label" to DeviceInfo.label(
                runCatching { Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME) }.getOrNull(),
                Build.MODEL, model
            ),
            "hardware" to DeviceInfo.hardware(
                Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID), account
            ),
            "kind" to if (resources.configuration.smallestScreenWidthDp >= 600) "tablet" else "phone",
            "os" to "Android ${Build.VERSION.RELEASE}",
            "app" to runCatching { packageManager.getPackageInfo(packageName, 0).versionName }.getOrNull()
        )
    }

    private fun onboardingPermissions(): Map<String, Boolean> {
        val notifications = getSystemService(NotificationManager::class.java)
        val alarms = getSystemService(AlarmManager::class.java)
        return AccessRules.status(
            Build.VERSION.SDK_INT,
            notifications.areNotificationsEnabled(),
            listOf("schedule.standard", "schedule.audio")
                .map { notifications.getNotificationChannel(it)?.importance },
            exact = { Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms() },
            declared = {
                checkSelfPermission("android.permission.USE_FULL_SCREEN_INTENT") ==
                    PackageManager.PERMISSION_GRANTED
            },
            full = { Build.VERSION.SDK_INT < 34 || notifications.canUseFullScreenIntent() }
        )
    }

    private fun openOnboardingPermission(permission: String?): Boolean {
        val packageUri = Uri.parse("package:$packageName")
        return AccessRules.open(permission, Build.VERSION.SDK_INT) { page ->
            val intent = when (page) {
                "sound" -> Intent(Settings.ACTION_SOUND_SETTINGS)
                "notifications" -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                "exact" -> Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, packageUri)
                "fullscreen" -> Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, packageUri)
                else -> Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri)
            }
            try {
                startActivity(intent)
                true
            } catch (_: ActivityNotFoundException) {
                false
            } catch (_: SecurityException) {
                // Some makers keep a page to themselves.
                false
            }
        }
    }

    private companion object {
        const val EXPORT_REQUEST = 6142
        const val IMAGE_REQUEST = 6143
        const val MAX_IMAGES = 10
        const val MAX_IMAGE_BYTES = 30L * 1024 * 1024
    }
}
