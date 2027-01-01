package com.balatro.native_mobile;

import android.content.pm.ActivityInfo;
import android.content.res.Configuration;
import android.os.Build;
import android.os.Bundle;
import android.view.View;
import android.view.WindowManager;

import org.love2d.android.GameActivity;

import java.util.Locale;

/**
 * Native LÖVE 11.5 (SDL2 + LuaJIT + OpenGL ES 3) Activity tailored for mobile & Huawei foldables:
 * - Edge-to-edge punch-hole cutout rendering (no black notch bars)
 * - Automatic landscape lock ONLY on regular narrow phones; Huawei foldables & tablets stay adaptive
 * - Sticky immersive full-screen + keep-screen-on
 */
public class BalatroActivity extends GameActivity {
    private static final String[] HUAWEI_FOLD_PREFIXES = {
        "TAH-", "TET-", "PAL-", "ALT-", "ICL-", "GRL-",
        "VLI-", "BAL-", "LEM-", "VER-", "TSP-", "PSD-"
    };
    private static final String[] HUAWEI_FOLD_KEYWORDS = {
        "MATE X", "POCKET", "PURA X"
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        applyCutoutMode();
        applyAdaptiveOrientation();
        applyImmersive();
    }

    @Override
    public void onResume() {
        super.onResume();
        applyCutoutMode();
        applyAdaptiveOrientation();
        applyImmersive();
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) {
            applyImmersive();
        }
    }

    @Override
    public void onConfigurationChanged(Configuration newConfig) {
        super.onConfigurationChanged(newConfig);
        applyAdaptiveOrientation();
        applyImmersive();
    }

    private void applyCutoutMode() {
        WindowManager.LayoutParams lp = getWindow().getAttributes();
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            lp.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS;
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            lp.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
        }
        getWindow().setAttributes(lp);
    }

    private void applyImmersive() {
        View decor = getWindow().getDecorView();
        decor.setSystemUiVisibility(
            View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
            | View.SYSTEM_UI_FLAG_LAYOUT_STABLE
            | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
            | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
            | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
            | View.SYSTEM_UI_FLAG_FULLSCREEN
        );
    }

    private boolean isHuaweiFoldable() {
        String mfr = (Build.MANUFACTURER != null ? Build.MANUFACTURER : "").toUpperCase(Locale.US);
        String brand = (Build.BRAND != null ? Build.BRAND : "").toUpperCase(Locale.US);
        boolean isHw = mfr.contains("HUAWEI") || mfr.contains("HONOR")
            || brand.contains("HUAWEI") || brand.contains("HONOR");
        if (!isHw) return false;
        String model = (Build.MODEL != null ? Build.MODEL : "").toUpperCase(Locale.US);
        for (String p : HUAWEI_FOLD_PREFIXES) {
            if (model.startsWith(p)) return true;
        }
        for (String kw : HUAWEI_FOLD_KEYWORDS) {
            if (model.contains(kw)) return true;
        }
        return false;
    }

    private void applyAdaptiveOrientation() {
        int swDp = getResources().getConfiguration().smallestScreenWidthDp;
        boolean regularNarrowPhone = (!isHuaweiFoldable()) && (swDp > 0 && swDp < 520);
        int target = regularNarrowPhone
            ? ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            : ActivityInfo.SCREEN_ORIENTATION_FULL_USER;
        if (getRequestedOrientation() != target) {
            setRequestedOrientation(target);
        }
    }
}
