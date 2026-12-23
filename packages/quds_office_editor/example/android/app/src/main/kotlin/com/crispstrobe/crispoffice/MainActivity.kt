package com.crispstrobe.crispoffice

import android.app.KeyguardManager
import android.app.admin.DevicePolicyManager
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Xml
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import org.xmlpull.v1.XmlPullParser
import org.xmlpull.v1.XmlPullParserException

/// Periodic OS JobService forwarding Android background wakes into the active
/// Flutter `crispoffice/background_sync` MethodChannel when the engine is running.
class CrispOfficeBackgroundSyncJobService : JobService() {
    override fun onStartJob(params: JobParameters?): Boolean {
        val channel = MainActivity.activeBackgroundSyncChannel
        if (channel == null) {
            return false
        }
        Handler(Looper.getMainLooper()).post {
            channel.invokeMethod(
                "onBackgroundFetch",
                null,
                object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        jobFinished(params, false)
                    }

                    override fun error(code: String, message: String?, details: Any?) {
                        jobFinished(params, true)
                    }

                    override fun notImplemented() {
                        jobFinished(params, false)
                    }
                },
            )
        }
        return true
    }

    override fun onStopJob(params: JobParameters?): Boolean = true
}

class MainActivity : FlutterActivity() {
    companion object {
        private const val BACKGROUND_SYNC_JOB_ID = 74201
        private const val EXTRA_CUSTOM_TABS_SESSION = "android.support.customtabs.extra.SESSION"
        @Volatile
        internal var activeBackgroundSyncChannel: MethodChannel? = null
    }

    private var pendingOAuthResult: MethodChannel.Result? = null
    private var pendingOAuthScheme: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, "crispoffice/font-catalog")
            .setMethodCallHandler { call, result ->
                if (call.method == "availableFamilies") {
                    result.success(namedFontFamilies())
                } else {
                    result.notImplemented()
                }
            }

        MethodChannel(messenger, "crispoffice/exchange-policy")
            .setMethodCallHandler { call, result ->
                val seconds = (call.arguments as? Number)?.toInt()
                if (seconds == null || seconds <= 0 || seconds >= 9999) {
                    result.error("invalid_timeout", null, null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "checkInactivityLock" -> result.success(androidInactivityLockCompliant(seconds))
                    "applyInactivityLock" -> {
                        if (androidInactivityLockCompliant(seconds)) {
                            result.success(true)
                        } else {
                            openAndroidLockSettings()
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // RFC 8252 mobile OAuth2 PKCE via Chrome Custom Tabs intent + custom-scheme callback
        MethodChannel(messenger, "crispoffice/mobile_oauth")
            .setMethodCallHandler { call, result ->
                if (call.method != "authenticate") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val url = call.argument<String>("url")
                val scheme = call.argument<String>("callbackScheme")
                if (url.isNullOrEmpty() || scheme.isNullOrEmpty()) {
                    result.success(null)
                    return@setMethodCallHandler
                }
                pendingOAuthResult?.success(null)
                pendingOAuthResult = result
                pendingOAuthScheme = scheme
                launchCustomTab(url)
            }

        // Android JobScheduler periodic background sync & push wake bridge
        val bgChannel = MethodChannel(messenger, "crispoffice/background_sync")
        activeBackgroundSyncChannel = bgChannel
        bgChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "registerPeriodicSync" -> {
                    val intervalSec = call.argument<Int>("minimumIntervalSeconds") ?: 900
                    val requiresNetwork = call.argument<Boolean>("requiresNetwork") ?: true
                    val requiresCharging = call.argument<Boolean>("requiresCharging") ?: false
                    result.success(
                        schedulePeriodicJob(
                            intervalMillis = (intervalSec.coerceAtLeast(900)).toLong() * 1000L,
                            requiresNetwork = requiresNetwork,
                            requiresCharging = requiresCharging,
                        ),
                    )
                }
                "cancelPeriodicSync" -> {
                    val scheduler = getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler
                    scheduler?.cancel(BACKGROUND_SYNC_JOB_ID)
                    result.success(null)
                }
                "registerPushToken" -> {
                    // FCM token registration requires google-services configuration when enabled.
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        activeBackgroundSyncChannel = null
        pendingOAuthResult?.success(null)
        pendingOAuthResult = null
        pendingOAuthScheme = null
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleOAuthRedirectIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        handleOAuthRedirectIntent(intent)
    }

    private fun launchCustomTab(url: String) {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
            // Standard Chrome Custom Tabs session extra without requiring extra Gradle artifacts.
            val extras = Bundle().apply { putBinder(EXTRA_CUSTOM_TABS_SESSION, null) }
            putExtras(extras)
        }
        try {
            startActivity(intent)
        } catch (_: ActivityNotFoundException) {
            pendingOAuthResult?.success(null)
            pendingOAuthResult = null
            pendingOAuthScheme = null
        }
    }

    private fun handleOAuthRedirectIntent(intent: Intent?) {
        val data = intent?.data ?: return
        val expectedScheme = pendingOAuthScheme ?: return
        if (data.scheme.equals(expectedScheme, ignoreCase = true)) {
            val callback = pendingOAuthResult
            pendingOAuthResult = null
            pendingOAuthScheme = null
            callback?.success(data.toString())
        }
    }

    private fun schedulePeriodicJob(
        intervalMillis: Long,
        requiresNetwork: Boolean,
        requiresCharging: Boolean,
    ): Boolean {
        val scheduler = getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler ?: return false
        val service = ComponentName(this, CrispOfficeBackgroundSyncJobService::class.java)
        val builder = JobInfo.Builder(BACKGROUND_SYNC_JOB_ID, service)
            .setPeriodic(intervalMillis)
            .setRequiredNetworkType(
                if (requiresNetwork) JobInfo.NETWORK_TYPE_ANY else JobInfo.NETWORK_TYPE_NONE,
            )
            .setRequiresCharging(requiresCharging)
        return scheduler.schedule(builder.build()) == JobScheduler.RESULT_SUCCESS
    }

    private fun isDeviceSecure(): Boolean {
        val keyguard = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager ?: return false
        return keyguard.isDeviceSecure
    }

    /// Verifies Android screen lock and screen-off timeout conservatively.
    private fun androidInactivityLockCompliant(maxSeconds: Int): Boolean {
        if (!isDeviceSecure()) return false
        val screenOffMs = try {
            Settings.System.getInt(contentResolver, Settings.System.SCREEN_OFF_TIMEOUT).toLong()
        } catch (_: Settings.SettingNotFoundException) {
            return false
        } catch (_: SecurityException) {
            return false
        }
        if (screenOffMs <= 0L || screenOffMs >= Int.MAX_VALUE.toLong()) return false
        val dpmMaxMs = try {
            (getSystemService(Context.DEVICE_POLICY_SERVICE) as? DevicePolicyManager)
                ?.getMaximumTimeToLock(null) ?: 0L
        } catch (_: SecurityException) {
            0L
        }
        val effectiveIdleMs = if (dpmMaxMs in 1 until screenOffMs) dpmMaxMs else screenOffMs
        val lockAfterMs = try {
            Settings.Secure.getLong(
                contentResolver,
                "lock_screen_lock_after_timeout",
                5000L,
            ).coerceAtLeast(0L)
        } catch (_: SecurityException) {
            5000L
        }
        return effectiveIdleMs + lockAfterMs <= maxSeconds.toLong() * 1000L
    }

    private fun openAndroidLockSettings() {
        val preferred = if (!isDeviceSecure()) {
            Settings.ACTION_SECURITY_SETTINGS
        } else {
            Settings.ACTION_DISPLAY_SETTINGS
        }
        for (action in listOf(preferred, Settings.ACTION_SETTINGS)) {
            try {
                startActivity(Intent(action))
                return
            } catch (_: ActivityNotFoundException) {
                // Fall back to top-level Settings if the specific page is unavailable.
            } catch (_: SecurityException) {
                // Keep falling back if the vendor blocks the direct settings action.
            }
        }
    }

    private fun namedFontFamilies(): List<String> {
        val names = linkedSetOf<String>()
        // Flutter's Android font manager resolves the named families and aliases
        // from Android's font configuration. Font files alone have no such names.
        for (path in listOf(
            "/system/etc/fonts.xml",
            "/product/etc/fonts_customization.xml",
            "/vendor/etc/fonts.xml",
        )) {
            try {
                File(path).inputStream().use { stream ->
                    val parser = Xml.newPullParser()
                    parser.setInput(stream, null)
                    while (parser.next() != XmlPullParser.END_DOCUMENT) {
                        if (parser.eventType == XmlPullParser.START_TAG &&
                            (parser.name == "family" || parser.name == "alias")
                        ) {
                            parser.getAttributeValue(null, "name")?.let(names::add)
                        }
                    }
                }
            } catch (_: IOException) {
                // Optional product and vendor catalogs may be absent.
            } catch (_: XmlPullParserException) {
                // Keep catalog entries already found on this device.
            } catch (_: SecurityException) {
                // Some device builds restrict access to optional catalogs.
            }
        }
        return names.toList()
    }
}
