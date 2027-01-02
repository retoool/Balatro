#!/usr/bin/env node
/**
 * Exports local Steam Balatro saves (P1 / P2 / P3) into mobile-ready balatro_profile_v1 JSON files.
 * Zero external dependencies (Node 22 built-ins only).
 *
 * Usage:
 *   node native-mobile/scripts/export_steam_save.mjs [--src <dir>] [--out <dir>]
 */
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '..', '..');

function parseArg(flag, fallback) {
  const idx = process.argv.indexOf(flag);
  if (idx >= 0 && idx + 1 < process.argv.length) return process.argv[idx + 1];
  return fallback;
}

const DEFAULT_SRC = process.env.APPDATA
  ? path.join(process.env.APPDATA, 'Balatro')
  : path.join(process.env.HOME || '.', '.local', 'share', 'Balatro');
const SRC_DIR = path.resolve(parseArg('--src', DEFAULT_SRC));
const OUT_DIR = path.resolve(parseArg('--out', path.join(ROOT, 'native-mobile', 'dist', 'steam-save-export')));
const SAVE_FILES = ['profile.jkr', 'meta.jkr', 'save.jkr', 'unlock_notify.jkr'];

if (!fs.existsSync(SRC_DIR)) {
  console.error(`ERROR: Steam Balatro save directory not found: ${SRC_DIR}`);
  process.exit(1);
}

function decompressJkr(buf, filename) {
  const head = buf.subarray(0, 6).toString('utf8');
  if (head === 'return') return buf.toString('utf8');
  if (filename === 'unlock_notify.jkr') {
    try {
      return zlib.inflateRawSync(buf).toString('utf8');
    } catch {
      return buf.toString('utf8');
    }
  }
  return zlib.inflateRawSync(buf).toString('utf8');
}

function extractStats(luaText) {
  const pickNum = (key) => {
    const m = luaText.match(new RegExp(`\\["${key}"\\]=(-?\\d+(?:\\.\\d+)?)`));
    return m ? Number(m[1]) : null;
  };
  const pickStr = (key) => {
    const m = luaText.match(new RegExp(`\\["${key}"\\]="([^"]*)"`));
    return m ? m[1] : null;
  };
  return {
    name: pickStr('name'),
    c_wins: pickNum('c_wins'),
    c_losses: pickNum('c_losses'),
    c_hands_played: pickNum('c_hands_played'),
    c_rounds: pickNum('c_rounds'),
  };
}

fs.mkdirSync(OUT_DIR, { recursive: true });
let exportedCount = 0;

for (const slot of [1, 2, 3]) {
  const slotDir = path.join(SRC_DIR, String(slot));
  if (!fs.existsSync(slotDir) || !fs.statSync(slotDir).isDirectory()) continue;

  const files = {};
  let summary = { name: null, c_wins: null, c_losses: null, c_hands_played: null, c_rounds: null, has_active_run: false };
  const present = [];

  for (const fname of SAVE_FILES) {
    const fpath = path.join(slotDir, fname);
    if (!fs.existsSync(fpath)) continue;
    const rawBuf = fs.readFileSync(fpath);
    if (rawBuf.length === 0) continue;

    // Verify decompression works cleanly for core .jkr files
    const text = decompressJkr(rawBuf, fname);
    if (fname !== 'unlock_notify.jkr' && !text.trimStart().startsWith('return')) {
      throw new Error(`Invalid Lua table header in ${fpath}`);
    }
    if (fname === 'profile.jkr') {
      Object.assign(summary, extractStats(text));
    }
    if (fname === 'save.jkr') {
      summary.has_active_run = true;
    }

    // Store raw compressed bytes (matching Balatro's native .jkr format) as base64
    const storedBuf = (fname !== 'unlock_notify.jkr' && rawBuf.subarray(0, 6).toString('utf8') === 'return')
      ? zlib.deflateRawSync(rawBuf, { level: 1 })
      : rawBuf;
    files[fname] = storedBuf.toString('base64');
    present.push(fname);
  }

  if (present.length === 0) continue;

  const rawBackupDir = path.join(OUT_DIR, `raw_P${slot}`);
  fs.mkdirSync(rawBackupDir, { recursive: true });
  for (const fname of present) {
    fs.copyFileSync(path.join(slotDir, fname), path.join(rawBackupDir, fname));
  }

  const payload = {
    format: 'balatro_profile_v1',
    version: 1,
    slot,
    source: 'steam',
    profile_name: summary.name || `P${slot}`,
    exported_at: new Date().toISOString(),
    stats: summary,
    files,
  };

  const outJson = path.join(OUT_DIR, `balatro_steam_P${slot}.json`);
  const jsonText = JSON.stringify(payload);
  fs.writeFileSync(outJson, jsonText, 'utf8');
  exportedCount++;

  console.log(`==> Exported P${slot}: ${outJson}`);
  console.log(`    size=${Buffer.byteLength(jsonText, 'utf8')}B files=[${present.join(', ')}]`);
  console.log(`    name="${payload.profile_name}" wins=${summary.c_wins} losses=${summary.c_losses} hands=${summary.c_hands_played} rounds=${summary.c_rounds} active_run=${summary.has_active_run}`);
  console.log(`    raw backup: ${rawBackupDir}`);
}

if (exportedCount === 0) {
  console.log(`No Steam Balatro save slots (1/2/3) found in ${SRC_DIR}`);
  process.exit(1);
}
console.log(`==> Done. Exported ${exportedCount} slot(s) from ${SRC_DIR}`);
