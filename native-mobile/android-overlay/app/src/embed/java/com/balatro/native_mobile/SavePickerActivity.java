package com.balatro.native_mobile;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.net.Uri;
import android.os.Bundle;
import android.util.Log;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.Charset;
import java.util.Locale;

/**
 * Opaque portrait proxy Activity for SAF save import/export.
 * Keeps BalatroActivity locked in landscape (no SDL surface resize / flicker)
 * while letting Android's system document picker inherit portrait orientation.
 */
public class SavePickerActivity extends Activity {
    private static final String TAG = "BalatroSavePicker";

    public static final String EXTRA_ACTION = "save_io_action";
    public static final String EXTRA_SLOT = "save_io_slot";
    public static final String EXTRA_ID = "save_io_id";
    public static final String EXTRA_FILENAME = "save_io_filename";

    private static final String STATE_SAF_LAUNCHED = "saf_launched";
    private static final int REQ_EXPORT_SAVE = 4201;
    private static final int REQ_IMPORT_SAVE = 4202;
    private static final int MAX_IMPORT_BYTES = 4 * 1024 * 1024;
    private static final Charset UTF8 = Charset.forName("UTF-8");

    private static volatile boolean active = false;

    private String action = "";
    private int slot = 1;
    private String reqId = "";
    private String filename = "balatro_P1.json";
    private boolean safLaunched = false;
    private boolean resultWritten = false;

    public static boolean isRunning() {
        return active;
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        active = true;

        try {
            setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_PORTRAIT);
        } catch (Throwable t) {
            Log.w(TAG, "Failed locking portrait orientation: " + t.getMessage());
        }

        Intent launch = getIntent();
        if (launch != null) {
            String a = launch.getStringExtra(EXTRA_ACTION);
            action = a != null ? a : "";
            slot = launch.getIntExtra(EXTRA_SLOT, 1);
            if (slot < 1 || slot > 3) slot = 1;
            String id = launch.getStringExtra(EXTRA_ID);
            reqId = id != null ? id : "";
            String fn = launch.getStringExtra(EXTRA_FILENAME);
            if (fn != null && !fn.isEmpty()) filename = fn;
        }
        Log.i(TAG, "onCreate action=" + action + " slot=" + slot + " id=" + reqId);

        if (savedInstanceState != null) {
            safLaunched = savedInstanceState.getBoolean(STATE_SAF_LAUNCHED, false);
        }

        if (!safLaunched) {
            safLaunched = true;
            launchSafPicker();
        }
    }

    @Override
    protected void onSaveInstanceState(Bundle outState) {
        super.onSaveInstanceState(outState);
        outState.putBoolean(STATE_SAF_LAUNCHED, safLaunched);
    }

    private void launchSafPicker() {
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
                finishWithStatus("error", "unknown action");
            }
        } catch (Throwable t) {
            Log.w(TAG, "Failed launching SAF picker: " + t.getMessage());
            finishWithStatus("error", t.getMessage());
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode != REQ_EXPORT_SAVE && requestCode != REQ_IMPORT_SAVE) {
            return;
        }

        if (resultCode != RESULT_OK || data == null || data.getData() == null) {
            finishWithStatus("cancel", "cancelled");
            return;
        }

        Uri uri = data.getData();
        try {
            if (requestCode == REQ_EXPORT_SAVE) {
                File src = new File(getSaveRoot(), "save_io_export_data.json");
                if (!src.exists()) {
                    finishWithStatus("error", "missing export payload");
                    return;
                }
                try (FileInputStream fis = new FileInputStream(src);
                     OutputStream os = getContentResolver().openOutputStream(uri, "wt")) {
                    if (os == null) {
                        finishWithStatus("error", "cannot open output stream");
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
                finishWithStatus("ok", "saved");
            } else {
                ByteArrayOutputStream bos = new ByteArrayOutputStream();
                try (InputStream is = getContentResolver().openInputStream(uri)) {
                    if (is == null) {
                        finishWithStatus("error", "cannot open input stream");
                        return;
                    }
                    byte[] buf = new byte[8192];
                    int n;
                    int total = 0;
                    while ((n = is.read(buf)) > 0) {
                        total += n;
                        if (total > MAX_IMPORT_BYTES) {
                            finishWithStatus("error", "file too large");
                            return;
                        }
                        bos.write(buf, 0, n);
                    }
                }
                writeAtomically(new File(getSaveRoot(), "save_io_import_data.json"), bos.toByteArray());
                finishWithStatus("ok", "loaded");
            }
        } catch (Throwable t) {
            Log.w(TAG, "SAF save I/O failed: " + t.getMessage());
            finishWithStatus("error", t.getMessage());
        }
    }

    private File getSaveRoot() {
        return new File(getFilesDir(), "save/BalatroMobile");
    }

    private void writeSaveIoResult(String status, String message) {
        String safeMsg = (message == null ? "" : message).replace('\n', ' ').replace('\r', ' ');
        String payload = String.format(
            Locale.US,
            "status=%s\naction=%s\nslot=%d\nid=%s\nmessage=%s\n",
            status, action == null ? "" : action, slot, reqId == null ? "" : reqId, safeMsg
        );
        writeAtomically(new File(getSaveRoot(), "save_io_res.txt"), payload.getBytes(UTF8));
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
            Log.w(TAG, "Failed writing file " + target.getName() + ": " + t.getMessage());
        }
    }

    private void finishWithStatus(String status, String message) {
        Log.i(TAG, "finishWithStatus status=" + status + " message=" + message);
        if (!resultWritten) {
            resultWritten = true;
            writeSaveIoResult(status, message);
        }
        active = false;
        setResult("ok".equals(status) ? RESULT_OK : RESULT_CANCELED);
        finish();
        overridePendingTransition(0, 0);
    }

    @Override
    protected void onDestroy() {
        if (isFinishing()) {
            if (!resultWritten) {
                resultWritten = true;
                writeSaveIoResult("cancel", "cancelled");
            }
            active = false;
        }
        super.onDestroy();
    }
}
