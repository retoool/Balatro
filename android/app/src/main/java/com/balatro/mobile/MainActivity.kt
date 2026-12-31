package com.balatro.mobile

import android.annotation.SuppressLint
import android.content.pm.ActivityInfo
import android.content.pm.ApplicationInfo
import android.content.res.Configuration
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.WindowManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.Toast
import androidx.activity.OnBackPressedCallback
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import org.json.JSONObject

/**
 * Full-screen WebView host for Balatro Mobile with native SQLite storage,
 * Huawei foldable posture/hinge adaptation, SAF save import/export, and lifecycle hooks.
 */
class MainActivity : AppCompatActivity() {

    private lateinit var rootContainer: FrameLayout
    private lateinit var webView: WebView
    private lateinit var dbHelper: SaveDbHelper
    private lateinit var assetHandler: LocalAssetHandler
    private lateinit var foldableController: FoldableController

    private var pendingExportJson: String? = null
    private var lastBackPressMs: Long = 0L
    private var userOrientationMode: String = "auto"

    private val exportSaveLauncher =
        registerForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri ->
            val payload = pendingExportJson
            pendingExportJson = null
            if (uri == null || payload == null) return@registerForActivityResult
            try {
                contentResolver.openOutputStream(uri)?.use { out ->
                    out.write(payload.toByteArray(Charsets.UTF_8))
                }
                Toast.makeText(this, getString(R.string.save_exported), Toast.LENGTH_SHORT).show()
            } catch (_: Exception) {
                Toast.makeText(this, getString(R.string.save_export_failed), Toast.LENGTH_SHORT).show()
            }
        }

    private val importSaveLauncher =
        registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
            if (uri == null) return@registerForActivityResult
            try {
                val text = contentResolver.openInputStream(uri)?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }
                    ?: return@registerForActivityResult
                val quoted = JSONObject.quote(text)
                webView.evaluateJavascript("if (window.ATB_ON_NATIVE_IMPORT) window.ATB_ON_NATIVE_IMPORT($quoted);", null)
            } catch (_: Exception) {
                Toast.makeText(this, getString(R.string.save_import_failed), Toast.LENGTH_SHORT).show()
            }
        }

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        // Draw edge-to-edge into the camera cutout/notch area instead of leaving a black safe-area bar.
        window.attributes = window.attributes.apply {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }

        dbHelper = SaveDbHelper(applicationContext)
        assetHandler = LocalAssetHandler(assets)

        rootContainer = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
        }
        webView = WebView(this).apply {
            setBackgroundColor(Color.BLACK)
            isFocusable = true
            isFocusableInTouchMode = true
            overScrollMode = View.OVER_SCROLL_NEVER
        }
        rootContainer.addView(
            webView,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
            )
        )
        setContentView(rootContainer)
        applyImmersiveMode()

        val isDebuggable = (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        WebView.setWebContentsDebuggingEnabled(isDebuggable)

        webView.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            databaseEnabled = true
            mediaPlaybackRequiresUserGesture = false
            useWideViewPort = true
            loadWithOverviewMode = true
            setSupportZoom(false)
            builtInZoomControls = false
            displayZoomControls = false
            allowFileAccess = false
            allowContentAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
        }

        webView.addJavascriptInterface(BalatroJsBridge(this, dbHelper), "BalatroNative")
        webView.webChromeClient = WebChromeClient()
        webView.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest) =
                assetHandler.handle(request)

            override fun onPageFinished(view: WebView?, url: String?) {
                super.onPageFinished(view, url)
                foldableController.refresh()
            }
        }

        foldableController = FoldableController(this, webView, rootContainer) { autoLandscape ->
            if (userOrientationMode == "auto") {
                val target = if (autoLandscape) {
                    ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                } else {
                    ActivityInfo.SCREEN_ORIENTATION_USER
                }
                if (requestedOrientation != target) requestedOrientation = target
            }
        }
        foldableController.start()

        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                webView.evaluateJavascript(
                    "(window.ATB_ON_BACK_PRESSED ? window.ATB_ON_BACK_PRESSED() : 'exit')"
                ) { raw ->
                    val result = raw?.trim('"') ?: "exit"
                    if (result == "exit") {
                        val now = System.currentTimeMillis()
                        if (now - lastBackPressMs <= 2000L) {
                            finish()
                        } else {
                            lastBackPressMs = now
                            Toast.makeText(this@MainActivity, getString(R.string.exit_confirm), Toast.LENGTH_SHORT).show()
                        }
                    }
                }
            }
        })

        webView.loadUrl("${LocalAssetHandler.ORIGIN}/index.html")
    }

    fun applyOrientationMode(mode: String) {
        val target = when (mode) {
            "landscape" -> {
                userOrientationMode = "landscape"
                ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            }
            "portrait" -> {
                userOrientationMode = "portrait"
                ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
            }
            "auto-landscape" -> {
                userOrientationMode = "auto"
                ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            }
            else -> {
                userOrientationMode = "auto"
                if (foldableController.shouldAutoLandscape()) {
                    ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                } else {
                    ActivityInfo.SCREEN_ORIENTATION_USER
                }
            }
        }
        if (requestedOrientation != target) requestedOrientation = target
    }

    fun startExportSave(filename: String, jsonContent: String) {
        pendingExportJson = jsonContent
        exportSaveLauncher.launch(filename)
    }

    fun startImportSave() {
        importSaveLauncher.launch(arrayOf("application/json", "text/plain", "*/*"))
    }

    private fun applyImmersiveMode() {
        val controller = WindowInsetsControllerCompat(window, rootContainer)
        controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        controller.hide(WindowInsetsCompat.Type.systemBars())
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) applyImmersiveMode()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        applyImmersiveMode()
        foldableController.refresh()
    }

    override fun onPause() {
        webView.evaluateJavascript("if (window.ATB_ON_LIFECYCLE) window.ATB_ON_LIFECYCLE('pause');", null)
        webView.onPause()
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        applyImmersiveMode()
        webView.onResume()
        webView.evaluateJavascript("if (window.ATB_ON_LIFECYCLE) window.ATB_ON_LIFECYCLE('resume');", null)
        foldableController.refresh()
    }

    override fun onDestroy() {
        rootContainer.removeView(webView)
        webView.destroy()
        dbHelper.close()
        super.onDestroy()
    }
}
