package com.balatro.mobile

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import org.json.JSONObject

/**
 * Thread-safe SQLite save store using WAL mode and rolling atomic-import backups.
 * Mirrors the Lua virtual filesystem files (settings.jkr, profile.jkr, save.jkr, meta.jkr, etc.).
 */
class SaveDbHelper(context: Context) :
    SQLiteOpenHelper(context, DB_NAME, null, DB_VERSION) {

    companion object {
        const val DB_NAME = "balatro_saves.db"
        private const val DB_VERSION = 1
        private const val TABLE_FILES = "kv_files"
        private const val TABLE_BACKUPS = "save_backups"
        private const val MAX_BACKUPS = 5
    }

    override fun onConfigure(db: SQLiteDatabase) {
        super.onConfigure(db)
        db.enableWriteAheadLogging()
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS $TABLE_FILES (
                path TEXT PRIMARY KEY,
                content TEXT NOT NULL,
                size INTEGER NOT NULL,
                updated_at INTEGER NOT NULL
            )
            """.trimIndent()
        )
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS $TABLE_BACKUPS (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                created_at INTEGER NOT NULL,
                reason TEXT NOT NULL,
                payload TEXT NOT NULL
            )
            """.trimIndent()
        )
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        onCreate(db)
    }

    @Synchronized
    fun getAllFilesJson(): String {
        val result = JSONObject()
        val db = readableDatabase
        db.rawQuery("SELECT path, content FROM $TABLE_FILES", null).use { cursor ->
            val pathIdx = cursor.getColumnIndexOrThrow("path")
            val contentIdx = cursor.getColumnIndexOrThrow("content")
            while (cursor.moveToNext()) {
                result.put(cursor.getString(pathIdx), cursor.getString(contentIdx))
            }
        }
        return result.toString()
    }

    @Synchronized
    fun setFile(path: String, content: String): Boolean {
        return try {
            val db = writableDatabase
            val values = ContentValues().apply {
                put("path", path)
                put("content", content)
                put("size", content.toByteArray(Charsets.UTF_8).size)
                put("updated_at", System.currentTimeMillis())
            }
            db.insertWithOnConflict(TABLE_FILES, null, values, SQLiteDatabase.CONFLICT_REPLACE) != -1L
        } catch (_: Exception) {
            false
        }
    }

    @Synchronized
    fun removeFile(path: String): Boolean {
        return try {
            val db = writableDatabase
            db.delete(TABLE_FILES, "path = ?", arrayOf(path)) >= 0
        } catch (_: Exception) {
            false
        }
    }

    @Synchronized
    fun importBatchJson(json: String): Boolean {
        val incoming = try {
            JSONObject(json)
        } catch (_: Exception) {
            return false
        }

        // Validate every entry is a string before touching the database.
        val entries = mutableListOf<Pair<String, String>>()
        val keys = incoming.keys()
        while (keys.hasNext()) {
            val key = keys.next()
            val value = incoming.opt(key)
            if (value !is String) return false
            entries.add(key to value)
        }

        val db = writableDatabase
        db.beginTransaction()
        return try {
            // Snapshot current save set as a rolling backup before replacing.
            val snapshot = JSONObject()
            db.rawQuery("SELECT path, content FROM $TABLE_FILES", null).use { cursor ->
                val pathIdx = cursor.getColumnIndexOrThrow("path")
                val contentIdx = cursor.getColumnIndexOrThrow("content")
                while (cursor.moveToNext()) {
                    snapshot.put(cursor.getString(pathIdx), cursor.getString(contentIdx))
                }
            }
            if (snapshot.length() > 0) {
                val backupValues = ContentValues().apply {
                    put("created_at", System.currentTimeMillis())
                    put("reason", "pre_import")
                    put("payload", snapshot.toString())
                }
                db.insert(TABLE_BACKUPS, null, backupValues)
                db.execSQL(
                    """
                    DELETE FROM $TABLE_BACKUPS
                    WHERE id NOT IN (
                        SELECT id FROM $TABLE_BACKUPS ORDER BY id DESC LIMIT $MAX_BACKUPS
                    )
                    """.trimIndent()
                )
            }

            db.delete(TABLE_FILES, null, null)
            val now = System.currentTimeMillis()
            for ((path, content) in entries) {
                val values = ContentValues().apply {
                    put("path", path)
                    put("content", content)
                    put("size", content.toByteArray(Charsets.UTF_8).size)
                    put("updated_at", now)
                }
                db.insertWithOnConflict(TABLE_FILES, null, values, SQLiteDatabase.CONFLICT_REPLACE)
            }
            db.setTransactionSuccessful()
            true
        } catch (_: Exception) {
            false
        } finally {
            db.endTransaction()
        }
    }

    @Synchronized
    fun getStatsJson(): String {
        val db = readableDatabase
        var fileCount = 0
        var totalBytes = 0L
        var backupCount = 0

        db.rawQuery("SELECT COUNT(*), COALESCE(SUM(size), 0) FROM $TABLE_FILES", null).use { c ->
            if (c.moveToFirst()) {
                fileCount = c.getInt(0)
                totalBytes = c.getLong(1)
            }
        }
        db.rawQuery("SELECT COUNT(*) FROM $TABLE_BACKUPS", null).use { c ->
            if (c.moveToFirst()) {
                backupCount = c.getInt(0)
            }
        }

        return JSONObject().apply {
            put("engine", "sqlite")
            put("dbName", DB_NAME)
            put("fileCount", fileCount)
            put("totalBytes", totalBytes)
            put("backupCount", backupCount)
            put("walMode", db.isWriteAheadLoggingEnabled)
        }.toString()
    }
}
