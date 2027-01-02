#!/usr/bin/env node
/**
 * Applies Balatro native mobile overlay & game.love into a checked-out love2d/love-android (11.x) tree.
 * Usage: node native-mobile/scripts/apply_love_android_overlay.mjs [love-android-dir]
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '..', '..');
const LOVE_DIR = path.resolve(process.argv[2] || path.join(ROOT, 'native-mobile', '.build', 'love-android'));
const GAME_LOVE = path.join(ROOT, 'native-mobile', 'dist', 'game.love');
const OVERLAY_DIR = path.join(ROOT, 'native-mobile', 'android-overlay');

if (!fs.existsSync(LOVE_DIR)) {
  throw new Error(`love-android directory not found: ${LOVE_DIR}`);
}
if (!fs.existsSync(GAME_LOVE)) {
  throw new Error(`game.love not found: ${GAME_LOVE}. Run "node native-mobile/build_love.mjs" first.`);
}

function copyDir(src, dst) {
  fs.mkdirSync(dst, { recursive: true });
  for (const entry of fs.readdirSync(src, { withFileTypes: true })) {
    const s = path.join(src, entry.name);
    const d = path.join(dst, entry.name);
    if (entry.isDirectory()) copyDir(s, d);
    else fs.copyFileSync(s, d);
  }
}

// 1. Embed game.love
const embedAssets = path.join(LOVE_DIR, 'app', 'src', 'embed', 'assets');
fs.mkdirSync(embedAssets, { recursive: true });
fs.copyFileSync(GAME_LOVE, path.join(embedAssets, 'game.love'));
console.log('==> Copied game.love ->', path.join(embedAssets, 'game.love'));

// 2. Apply overlay files (Manifest, BalatroActivity, localized strings)
copyDir(OVERLAY_DIR, LOVE_DIR);
console.log('==> Applied android-overlay ->', LOVE_DIR);

// 3. Adaptive + mipmap + round + love.png icons are bundled directly in android-overlay/app/src/embed/res/
console.log('==> Launcher icon suite included via android-overlay (mdpi..xxxhdpi + round + adaptive v26)');

// 4. Patch gradle.properties in love-android (monotonic versionCode for overwrite-install)
const gpPath = path.join(LOVE_DIR, 'gradle.properties');
let gp = fs.existsSync(gpPath) ? fs.readFileSync(gpPath, 'utf8') : '';
const runNum = parseInt(process.env.GITHUB_RUN_NUMBER || '1', 10);
const versionCode = String(100 + (Number.isFinite(runNum) && runNum > 0 ? runNum : 1));
const props = {
  'app.application_id': 'com.balatro.native_mobile',
  'app.name': 'Balatro',
  'app.version_code': versionCode,
  'app.version_name': '1.0.0',
  'app.orientation': 'fullUser',
};
console.log(`==> Using app.version_code=${versionCode}`);
for (const [k, v] of Object.entries(props)) {
  const re = new RegExp(`^${k.replace(/\./g, '\\.')}\\s*=.*$`, 'm');
  if (re.test(gp)) gp = gp.replace(re, `${k}=${v}`);
  else gp += `\n${k}=${v}`;
}
// Remove conflicting byte array name if present
gp = gp.replace(/^app\.name_byte_array\s*=.*$/m, '');
fs.writeFileSync(gpPath, gp.trim() + '\n', 'utf8');
console.log('==> Patched gradle.properties');

// 5. Fixed debug signing keystore + minSdk 21 + window-java + kotlin-bom + Java 8 compileOptions
const keystorePath = path.join(LOVE_DIR, 'app', 'balatro-debug.p12');
if (!fs.existsSync(keystorePath)) {
  throw new Error(`Missing fixed debug keystore after overlay copy: ${keystorePath}`);
}
const appGradlePath = path.join(LOVE_DIR, 'app', 'build.gradle');
if (fs.existsSync(appGradlePath)) {
  let gradle = fs.readFileSync(appGradlePath, 'utf8');
  gradle = gradle.replace(/\bminSdk\s+\d+\b/, 'minSdk 21');
  if (!gradle.includes('balatro-debug.p12')) {
    gradle = gradle.replace(
      /android\s*\{/,
      `android {
    signingConfigs {
        debug {
            storeFile file('balatro-debug.p12')
            storeType 'PKCS12'
            storePassword 'android'
            keyAlias 'balatrodebug'
            keyPassword 'android'
        }
    }`
    );
  }
  if (!gradle.includes('compileOptions')) {
    gradle = gradle.replace(
      /android\s*\{/,
      "android {\n    compileOptions {\n        sourceCompatibility JavaVersion.VERSION_1_8\n        targetCompatibility JavaVersion.VERSION_1_8\n    }"
    );
  }
  if (!gradle.includes('androidx.window:window-java')) {
    gradle = gradle.replace(
      /dependencies\s*\{/,
      "dependencies {\n    implementation platform('org.jetbrains.kotlin:kotlin-bom:1.8.22')\n    implementation 'androidx.window:window-java:1.2.0'"
    );
    fs.writeFileSync(appGradlePath, gradle, 'utf8');
    console.log('==> Injected kotlin-bom:1.8.22 + androidx.window:window-java:1.2.0 + Java 8 compileOptions into app/build.gradle');
  } else if (!gradle.includes('kotlin-bom')) {
    gradle = gradle.replace(
      /dependencies\s*\{/,
      "dependencies {\n    implementation platform('org.jetbrains.kotlin:kotlin-bom:1.8.22')"
    );
    fs.writeFileSync(appGradlePath, gradle, 'utf8');
    console.log('==> Injected kotlin-bom:1.8.22 into app/build.gradle');
  } else {
    fs.writeFileSync(appGradlePath, gradle, 'utf8');
    console.log('==> androidx.window:window-java + kotlin-bom already present in app/build.gradle');
  }
}

// 6. Verify launcher manifest override exists
const manifestPath = path.join(LOVE_DIR, 'app', 'src', 'embed', 'AndroidManifest.xml');
const manifest = fs.readFileSync(manifestPath, 'utf8');
if (!manifest.includes('com.balatro.native_mobile.BalatroActivity')) {
  throw new Error('Overlay AndroidManifest.xml missing BalatroActivity declaration!');
}
console.log('==> Overlay verified successfully.');
