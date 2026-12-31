package com.balatro.mobile

import android.os.Build
import android.view.View
import android.webkit.WebView
import androidx.appcompat.app.AppCompatActivity
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.window.layout.FoldingFeature
import androidx.window.layout.WindowInfoTracker
import androidx.window.layout.WindowLayoutInfo
import kotlinx.coroutines.launch
import org.json.JSONObject
import java.util.Locale

/**
 * Observes Jetpack WindowManager FoldingFeature and display cutouts/system-bar insets,
 * converting physical pixels to CSS pixels and pushing telemetry into window.ATB_ON_FOLD_STATE.
 * Automatically distinguishes Huawei foldables (Mate X / X3 / X5 / X6 / Mate XT / Pocket / Pura X)
 * from regular narrow phones so regular phones auto-rotate to landscape while foldables stay adaptive.
 */
class FoldableController(
    private val activity: AppCompatActivity,
    private val webView: WebView,
    private val rootView: View,
    private val onAutoOrientationSuggested: (Boolean) -> Unit = {}
) {
    companion object {
        private val HUAWEI_FOLD_PREFIXES = listOf(
            "TAH-", "TET-", "PAL-", "ALT-", "ICL-", "GRL-",
            "VLI-", "BAL-", "LEM-", "VER-", "TSP-", "PSD-"
        )
        private val HUAWEI_FOLD_KEYWORDS = listOf("MATE X", "POCKET", "PURA X")
    }

    private var posture: String = "NORMAL"
    private var hingeOrientation: String = "NONE"
    private var hasObservedFoldingFeature: Boolean = false
    private var hingeRect: JSONObject? = null
    private var insetsObj: JSONObject = JSONObject()
        .put("top", 0)
        .put("right", 0)
        .put("bottom", 0)
        .put("left", 0)

    fun start() {
        ViewCompat.setOnApplyWindowInsetsListener(rootView) { _, windowInsets ->
            updateInsets(windowInsets)
            emitState()
            windowInsets
        }
        ViewCompat.requestApplyInsets(rootView)
        onAutoOrientationSuggested(shouldAutoLandscape())

        val tracker = WindowInfoTracker.getOrCreate(activity)
        activity.lifecycleScope.launch {
            activity.repeatOnLifecycle(Lifecycle.State.STARTED) {
                tracker.windowLayoutInfo(activity).collect { layoutInfo ->
                    updateLayoutInfo(layoutInfo)
                    onAutoOrientationSuggested(shouldAutoLandscape())
                    emitState()
                }
            }
        }
    }

    fun refresh() {
        ViewCompat.getRootWindowInsets(rootView)?.let { updateInsets(it) }
        onAutoOrientationSuggested(shouldAutoLandscape())
        emitState()
    }

    fun isHuaweiFoldableDevice(): Boolean {
        if (hasObservedFoldingFeature) return true
        val manufacturer = (Build.MANUFACTURER ?: "").uppercase(Locale.US)
        val brand = (Build.BRAND ?: "").uppercase(Locale.US)
        val isHuawei = manufacturer.contains("HUAWEI") || manufacturer.contains("HONOR")
            || brand.contains("HUAWEI") || brand.contains("HONOR")
        if (!isHuawei) return false

        val model = (Build.MODEL ?: "").uppercase(Locale.US)
        return HUAWEI_FOLD_PREFIXES.any { model.startsWith(it) }
            || HUAWEI_FOLD_KEYWORDS.any { model.contains(it) }
    }

    /**
     * Returns true ONLY for regular non-foldable narrow phones (smallestScreenWidthDp < 520).
     * Huawei foldables (cover screen, unfolded square inner screen, or hover mode) always return false.
     */
    fun shouldAutoLandscape(): Boolean {
        if (posture != "NORMAL") return false
        if (isHuaweiFoldableDevice()) return false
        val swDp = activity.resources.configuration.smallestScreenWidthDp
        return swDp in 1 until 520
    }

    private fun updateInsets(windowInsets: WindowInsetsCompat) {
        val density = activity.resources.displayMetrics.density.coerceAtLeast(1f)
        val combined = windowInsets.getInsets(
            WindowInsetsCompat.Type.displayCutout() or WindowInsetsCompat.Type.systemBars()
        )
        insetsObj = JSONObject().apply {
            put("top", (combined.top / density).toInt().coerceAtLeast(0))
            put("right", (combined.right / density).toInt().coerceAtLeast(0))
            put("bottom", (combined.bottom / density).toInt().coerceAtLeast(0))
            put("left", (combined.left / density).toInt().coerceAtLeast(0))
        }
    }

    private fun updateLayoutInfo(layoutInfo: WindowLayoutInfo) {
        val feature = layoutInfo.displayFeatures.filterIsInstance<FoldingFeature>().firstOrNull()
        if (feature == null) {
            posture = "NORMAL"
            hingeOrientation = "NONE"
            hingeRect = null
            return
        }

        hasObservedFoldingFeature = true
        posture = when (feature.state) {
            FoldingFeature.State.HALF_OPENED -> "HALF_OPENED"
            FoldingFeature.State.FLAT -> "FLAT"
            else -> "NORMAL"
        }
        hingeOrientation = when (feature.orientation) {
            FoldingFeature.Orientation.HORIZONTAL -> "HORIZONTAL"
            FoldingFeature.Orientation.VERTICAL -> "VERTICAL"
            else -> "NONE"
        }

        val density = activity.resources.displayMetrics.density.coerceAtLeast(1f)
        val loc = IntArray(2)
        rootView.getLocationInWindow(loc)
        val b = feature.bounds
        val left = ((b.left - loc[0]) / density).toInt().coerceAtLeast(0)
        val top = ((b.top - loc[1]) / density).toInt().coerceAtLeast(0)
        val right = ((b.right - loc[0]) / density).toInt().coerceAtLeast(left)
        val bottom = ((b.bottom - loc[1]) / density).toInt().coerceAtLeast(top)

        hingeRect = JSONObject().apply {
            put("left", left)
            put("top", top)
            put("right", right)
            put("bottom", bottom)
            put("width", (right - left).coerceAtLeast(0))
            put("height", (bottom - top).coerceAtLeast(0))
        }
    }

    private fun emitState() {
        val payload = JSONObject().apply {
            put("posture", posture)
            put("hingeOrientation", hingeOrientation)
            if (hingeRect != null) put("hingeRect", hingeRect) else put("hingeRect", JSONObject.NULL)
            put("insets", insetsObj)
            put("manufacturer", Build.MANUFACTURER ?: "")
            put("model", Build.MODEL ?: "")
        }
        val js = "if (window.ATB_ON_FOLD_STATE) window.ATB_ON_FOLD_STATE(${payload});"
        webView.post {
            webView.evaluateJavascript(js, null)
        }
    }
}
