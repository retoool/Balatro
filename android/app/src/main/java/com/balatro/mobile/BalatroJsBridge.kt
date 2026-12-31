package com.balatro.mobile

import android.content.Context
import android.content.pm.ActivityInfo
import android.os.Build
import android.webkit.JavascriptInterface
import android.widget.Toast
import org.json.JSONObject
import java.util.Locale

/**
 * Exposes native SQLite storage, display preferences, orientation lock, device info,
 * and SAF save import/export to JS via `window.BalatroNative`.
 */
class BalatroJsBridge(
    private val activity: MainActivity,
    private val db: SaveDbHelper
) {
    private val prefs = activity.getSharedPreferences("balatro_mobile_prefs", Context.MODE_PRIVATE)

    @JavascriptInterface
    fun getAllFilesJson(): String = db.getAllFilesJson()

    @JavascriptInterface
    fun setFile(path: String, content: String): Boolean = db.setFile(path, content)

    @JavascriptInterface
    fun removeFile(path: String): Boolean = db.removeFile(path)

    @JavascriptInterface
    fun importBatchJson(json: String): Boolean = db.importBatchJson(json)

    @JavascriptInterface
    fun getStorageStatsJson(): String = db.getStatsJson()

    @JavascriptInterface
    fun getPref(key: String): String = prefs.getString(key, "") ?: ""

    @JavascriptInterface
    fun setPref(key: String, value: String) {
        prefs.edit().putString(key, value).apply()
    }

    @JavascriptInterface
    fun getDeviceInfoJson(): String {
        val manufacturer = Build.MANUFACTURER ?: ""
        val brand = Build.BRAND ?: ""
        val model = Build.MODEL ?: ""
        val lower = "$manufacturer $brand".lowercase(Locale.US)
        val isHuawei = lower.contains("huawei") || lower.contains("honor")
        return JSONObject().apply {
            put("manufacturer", manufacturer)
            put("brand", brand)
            put("model", model)
            put("sdkInt", Build.VERSION.SDK_INT)
            put("isHuawei", isHuawei)
        }.toString()
    }

    @JavascriptInterface
    fun setOrientation(mode: String) {
        activity.runOnUiThread {
            activity.requestedOrientation = when (mode) {
                "landscape" -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                "portrait" -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
                else -> ActivityInfo.SCREEN_ORIENTATION_USER
            }
        }
    }

    @JavascriptInterface
    fun exportSave(filename: String, jsonContent: String) {
        activity.runOnUiThread {
            activity.startExportSave(filename, jsonContent)
        }
    }

    @JavascriptInterface
    fun requestImportSave() {
        activity.runOnUiThread {
            activity.startImportSave()
        }
    }

    @JavascriptInterface
    fun showToast(msg: String) {
        activity.runOnUiThread {
            Toast.makeText(activity, msg, Toast.LENGTH_SHORT).show()
        }
    }
}
