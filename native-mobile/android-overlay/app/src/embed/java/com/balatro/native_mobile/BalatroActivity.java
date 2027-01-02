package com.balatro.native_mobile;

import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.res.Configuration;
import android.graphics.Rect;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import android.view.View;
import android.view.WindowManager;

import androidx.core.util.Consumer;
import androidx.window.java.layout.WindowInfoTrackerCallbackAdapter;
import androidx.window.layout.DisplayFeature;
import androidx.window.layout.FoldingFeature;
import androidx.window.layout.WindowInfoTracker;
import androidx.window.layout.WindowLayoutInfo;

import org.love2d.android.GameActivity;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.Charset;
import java.util.Locale;

/**
 * Native LÖVE 11.5 (SDL2 + LuaJIT + OpenGL ES 3) Activity tailored for mobile & foldables:
 * - Edge-to-edge punch-hole cutout rendering + GameActivity.setImmersiveMode(true) for real safe-area insets
 * - Automatic landscape lock ONLY on regular narrow phones; Huawei/Honor/Samsung/Xiaomi/OPPO/vivo foldables stay adaptive
 * - Jetpack WindowManager FoldingFeature listener writing fold_state.txt atomically for native Lua Tabletop Hover Mode
 * - Sticky immersive full-screen + keep-screen-on
 */
public class BalatroActivity extends GameActivity {
    private static final String TAG = "BalatroFoldable";

    private static final String[] HUAWEI_FOLD_PREFIXES = {
        "TAH-", "TET-", "PAL-", "ALT-", "ICL-", "GRL-",
        "VLI-", "BAL-", "LEM-", "VER-", "TSP-", "PSD-"
    };
    private static final String[] FOLD_KEYWORDS = {
        "MATE X", "POCKET", "PURA X", "MAGIC V",
        "FOLD", "FLIP", "FIND N", "X FOLD"
    };
    private static final String[] SAMSUNG_FOLD_PREFIXES = {
        "SM-F9", "SM-F7"
    };

    private static final int REQ_EXPORT_SAVE = 4101;
    private static final int REQ_IMPORT_SAVE = 4102;
    private static final int MAX_IMPORT_BYTES = 4 * 1024 * 1024;
    private static final long SAVE_IO_POLL_MS = 250L;

    private WindowInfoTrackerCallbackAdapter windowInfoTracker;
    private Consumer<WindowLayoutInfo> layoutInfoListener;
    private boolean hasObservedFoldingFeature = false;
    private String lastSerializedState = "";

    private Handler ioHandler;
    private Runnable ioPoller;
    private int pendingIoSlot = 1;
    private String pendingIoId = "";
    private String pendingIoAction = "";
    private boolean ioPickerOpen = false;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        setImmersiveMode(true); // Ensures GameActivity.shortEdgesMode = true so love.window.getSafeArea() works
        applyCutoutMode();
        applyAdaptiveOrientation();
        applyImmersive();

        try {
            windowInfoTracker = new WindowInfoTrackerCallbackAdapter(WindowInfoTracker.getOrCreate(this));
            layoutInfoListener = this::onWindowLayoutInfo;
        } catch (Throwable t) {
            Log.w(TAG, "WindowInfoTracker unavailable on this device: " + t.getMessage());
            windowInfoTracker = null;
            layoutInfoListener = null;
        }

        ioHandler = new Handler(Looper.getMainLooper());
        ioPoller = new Runnable() {
            @Override
            public void run() {
                checkSaveIoRequest();
                if (ioHandler != null) {
                    ioHandler.postDelayed(this, SAVE_IO_POLL_MS);
                }
            }
        };
    }

    @Override
    protected void onStart() {
        super.onStart();
        if (windowInfoTracker != null && layoutInfoListener != null) {
            try {
                windowInfoTracker.addWindowLayoutInfoListener(this, Runnable::run, layoutInfoListener);
            } catch (Throwable t) {
                Log.w(TAG, "Failed to register fold listener: " + t.getMessage());
            }
        }
    }

    @Override
    protected void onStop() {
        if (windowInfoTracker != null && layoutInfoListener != null) {
            try {
                windowInfoTracker.removeWindowLayoutInfoListener(layoutInfoListener);
            } catch (Throwable t) {
                Log.w(TAG, "Failed to unregister fold listener: " + t.getMessage());
            }
        }
        super.onStop();
    }

    @Override
    public void onResume() {
        super.onResume();
        setImmersiveMode(true);
        applyCutoutMode();
        applyAdaptiveOrientation();
        applyImmersive();
        if (ioHandler != null && ioPoller != null) {
            ioHandler.removeCallbacks(ioPoller);
            ioHandler.postDelayed(ioPoller, SAVE_IO_POLL_MS);
        }
    }

    @Override
    protected void onPause() {
        if (ioHandler != null && ioPoller != null) {
            ioHandler.removeCallbacks(ioPoller);
        }
        super.onPause();
    }

    private File getSaveRoot() {
        return new File(getFilesDir(), "save/BalatroMobile");
    }

    private void writeSaveIoResult(String status, String action, int slot, String id, String message) {
        String safeMsg = (message == null ? "" : message).replace('\n', ' ').replace('\r', ' ');
        String payload = String.format(
            Locale.US,
            "status=%s\naction=%s\nslot=%d\nid=%s\nmessage=%s\n",
            status, action == null ? "" : action, slot, id == null ? "" : id, safeMsg
        );
        writeAtomically(new File(getSaveRoot(), "save_io_res.txt"), payload.getBytes(UTF8));
    }

    private String readSmallTextFile(File f) {
        try (FileInputStream fis = new FileInputStream(f);
             ByteArrayOutputStream bos = new ByteArrayOutputStream()) {
            byte[] buf = new byte[4096];
            int n;
            while ((n = fis.read(buf)) > 0) {
                bos.write(buf, 0, n);
                if (bos.size() > 65536) break;
            }
            return new String(bos.toByteArray(), UTF8);
        } catch (Throwable t) {
            return null;
        }
    }

    private void checkSaveIoRequest() {
        if (ioPickerOpen) return;
        File reqFile = new File(getSaveRoot(), "save_io_req.txt");
        if (!reqFile.exists()) return;
        String text = readSmallTextFile(reqFile);
        //noinspection ResultOfMethodCallIgnored
        reqFile.delete();
        if (text == null || text.trim().isEmpty()) return;

        String action = "";
        int slot = 1;
        String id = "";
        String filename = "balatro_P1.json";
        for (String line : text.split("\n")) {
            String trimmed = line.trim();
            int eq = trimmed.indexOf('=');
            if (eq <= 0) continue;
            String k = trimmed.substring(0, eq).trim();
            String v = trimmed.substring(eq + 1).trim();
            if ("action".equals(k)) action = v;
            else if ("slot".equals(k)) {
                try { slot = Integer.parseInt(v); } catch (NumberFormatException ignored) {}
            } else if ("id".equals(k)) id = v;
            else if ("filename".equals(k) && !v.isEmpty()) filename = v;
        }
        if (slot < 1 || slot > 3) slot = 1;

        pendingIoSlot = slot;
        pendingIoId = id;
        pendingIoAction = action;
        ioPickerOpen = true;

        try {
            if ("export".equals(action)) {
                Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT);
                intent.addCategory(Intent.CATEGORY_OPENABLE);
                intent.setType("application/json");
                intent.putExtra(Intent.EXTRA_TITLE, filename);
                startActivityForResult(intent, REQ_EXPORT_SAVE);
            } else if ("import".equals(action)) {
                Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
                intent.addCategory(Intent.CATEGORY_OPENABLE);
                intent.setType("*/*");
                startActivityForResult(intent, REQ_IMPORT_SAVE);
            } else {
                ioPickerOpen = false;
                writeSaveIoResult("error", action, slot, id, "unknown action");
            }
        } catch (Throwable t) {
            ioPickerOpen = false;
            Log.w(TAG, "Failed launching SAF picker: " + t.getMessage());
            writeSaveIoResult("error", action, slot, id, t.getMessage());
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        if (requestCode == REQ_EXPORT_SAVE || requestCode == REQ_IMPORT_SAVE) {
            ioPickerOpen = false;
            int slot = pendingIoSlot;
            String id = pendingIoId;
            String action = requestCode == REQ_EXPORT_SAVE ? "export" : "import";

            if (resultCode != RESULT_OK || data == null || data.getData() == null) {
                writeSaveIoResult("cancel", action, slot, id, "cancelled");
                return;
            }
            Uri uri = data.getData();
            try {
                if (requestCode == REQ_EXPORT_SAVE) {
                    File src = new File(getSaveRoot(), "save_io_export_data.json");
                    if (!src.exists()) {
                        writeSaveIoResult("error", action, slot, id, "missing export payload");
                        return;
                    }
                    try (FileInputStream fis = new FileInputStream(src);
                         OutputStream os = getContentResolver().openOutputStream(uri, "wt")) {
                        if (os == null) {
                            writeSaveIoResult("error", action, slot, id, "cannot open output stream");
                            return;
                        }
                        byte[] buf = new byte[8192];
                        int n;
                        while ((n = fis.read(buf)) > 0) {
                            os.write(buf, 0, n);
                        }
                        os.flush();
                    }
                    //noinspection ResultOfMethodCallIgnored
                    src.delete();
                    writeSaveIoResult("ok", action, slot, id, "saved");
                } else {
                    ByteArrayOutputStream bos = new ByteArrayOutputStream();
                    try (InputStream is = getContentResolver().openInputStream(uri)) {
                        if (is == null) {
                            writeSaveIoResult("error", action, slot, id, "cannot open input stream");
                            return;
                        }
                        byte[] buf = new byte[8192];
                        int n;
                        int total = 0;
                        while ((n = is.read(buf)) > 0) {
                            total += n;
                            if (total > MAX_IMPORT_BYTES) {
                                writeSaveIoResult("error", action, slot, id, "file too large");
                                return;
                            }
                            bos.write(buf, 0, n);
                        }
                    }
                    writeAtomically(new File(getSaveRoot(), "save_io_import_data.json"), bos.toByteArray());
                    writeSaveIoResult("ok", action, slot, id, "loaded");
                }
            } catch (Throwable t) {
                Log.w(TAG, "SAF save I/O failed: " + t.getMessage());
                writeSaveIoResult("error", action, slot, id, t.getMessage());
            }
            return;
        }
        super.onActivityResult(requestCode, resultCode, data);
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
        applyCutoutMode();
        applyAdaptiveOrientation();
        applyImmersive();
    }

    private void onWindowLayoutInfo(WindowLayoutInfo layoutInfo) {
        String posture = "NORMAL";
        String orientation = "NONE";
        int left = 0, top = 0, right = 0, bottom = 0;
        boolean separating = false;

        if (layoutInfo != null) {
            for (DisplayFeature df : layoutInfo.getDisplayFeatures()) {
                if (df instanceof FoldingFeature) {
                    FoldingFeature ff = (FoldingFeature) df;
                    hasObservedFoldingFeature = true;
                    FoldingFeature.State st = ff.getState();
                    if (st == FoldingFeature.State.HALF_OPENED) {
                        posture = "HALF_OPENED";
                    } else if (st == FoldingFeature.State.FLAT) {
                        posture = "FLAT";
                    }
                    FoldingFeature.Orientation ori = ff.getOrientation();
                    if (ori == FoldingFeature.Orientation.HORIZONTAL) {
                        orientation = "HORIZONTAL";
                    } else if (ori == FoldingFeature.Orientation.VERTICAL) {
                        orientation = "VERTICAL";
                    }
                    Rect b = ff.getBounds();
                    if (b != null) {
                        left = Math.max(0, b.left);
                        top = Math.max(0, b.top);
                        right = Math.max(left, b.right);
                        bottom = Math.max(top, b.bottom);
                    }
                    separating = ff.isSeparating();
                    break;
                }
            }
        }

        boolean foldable = isFoldableDevice();
        String payload = String.format(
            Locale.US,
            "posture=%s\norientation=%s\nleft=%d\ntop=%d\nright=%d\nbottom=%d\nseparating=%d\nfoldable=%d\n",
            posture, orientation, left, top, right, bottom, separating ? 1 : 0, foldable ? 1 : 0
        );

        if (!payload.equals(lastSerializedState)) {
            lastSerializedState = payload;
            writeFoldStateFiles(payload);
            runOnUiThread(this::applyAdaptiveOrientation);
        }
    }

    private static final Charset UTF8 = Charset.forName("UTF-8");

    private void writeFoldStateFiles(String payload) {
        byte[] bytes = payload.getBytes(UTF8);
        writeAtomically(new File(getFilesDir(), "save/BalatroMobile/fold_state.txt"), bytes);
        File ext = getExternalFilesDir(null);
        if (ext != null) {
            writeAtomically(new File(ext, "fold_state.txt"), bytes);
        }
    }

    private void writeAtomically(File target, byte[] bytes) {
        try {
            File parent = target.getParentFile();
            if (parent != null && !parent.exists()) {
                //noinspection ResultOfMethodCallIgnored
                parent.mkdirs();
            }
            File tmp = new File(target.getAbsolutePath() + ".tmp");
            try (FileOutputStream fos = new FileOutputStream(tmp)) {
                fos.write(bytes);
                fos.flush();
            }
            if (!tmp.renameTo(target)) {
                try (FileOutputStream fos = new FileOutputStream(target)) {
                    fos.write(bytes);
                    fos.flush();
                }
                //noinspection ResultOfMethodCallIgnored
                tmp.delete();
            }
        } catch (Throwable t) {
            Log.w(TAG, "Failed writing fold_state.txt: " + t.getMessage());
        }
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

    private boolean isFoldableDevice() {
        if (hasObservedFoldingFeature) return true;
        String mfr = (Build.MANUFACTURER != null ? Build.MANUFACTURER : "").toUpperCase(Locale.US);
        String brand = (Build.BRAND != null ? Build.BRAND : "").toUpperCase(Locale.US);
        String model = (Build.MODEL != null ? Build.MODEL : "").toUpperCase(Locale.US);

        boolean isHw = mfr.contains("HUAWEI") || mfr.contains("HONOR")
            || brand.contains("HUAWEI") || brand.contains("HONOR");
        if (isHw) {
            for (String p : HUAWEI_FOLD_PREFIXES) {
                if (model.startsWith(p)) return true;
            }
        }
        if (mfr.contains("SAMSUNG") || brand.contains("SAMSUNG")) {
            for (String p : SAMSUNG_FOLD_PREFIXES) {
                if (model.startsWith(p)) return true;
            }
        }
        for (String kw : FOLD_KEYWORDS) {
            if (model.contains(kw)) return true;
        }
        return false;
    }

    private boolean isRegularNarrowPhone() {
        int swDp = getResources().getConfiguration().smallestScreenWidthDp;
        return (!isFoldableDevice()) && (swDp > 0 && swDp < 520);
    }

    @Override
    public void setRequestedOrientation(int requestedOrientation) {
        if (isRegularNarrowPhone()) {
            boolean isLandscape = requestedOrientation == ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                || requestedOrientation == ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE
                || requestedOrientation == ActivityInfo.SCREEN_ORIENTATION_REVERSE_LANDSCAPE
                || requestedOrientation == ActivityInfo.SCREEN_ORIENTATION_USER_LANDSCAPE;
            if (!isLandscape) {
                Log.i(TAG, "Clamping orientation request " + requestedOrientation + " -> SENSOR_LANDSCAPE");
                requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE;
            }
        }
        super.setRequestedOrientation(requestedOrientation);
    }

    private void applyAdaptiveOrientation() {
        int target = isRegularNarrowPhone()
            ? ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            : ActivityInfo.SCREEN_ORIENTATION_FULL_USER;
        if (getRequestedOrientation() != target) {
            setRequestedOrientation(target);
        }
    }
}
