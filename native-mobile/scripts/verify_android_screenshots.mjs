#!/usr/bin/env node
/**
 * Zero-dependency PNG quadrant brightness & variance verifier for Android emulator screenshots.
 * Fails immediately (exit code 1) if the screenshot is blank/black OR has a half-black/arc cutoff!
 * Usage: node native-mobile/scripts/verify_android_screenshots.mjs <png1> [png2 ...]
 */
import fs from 'node:fs';
import zlib from 'node:zlib';

function decodePng(filePath) {
  const buf = fs.readFileSync(filePath);
  if (buf.readUInt32BE(0) !== 0x89504e47 || buf.readUInt32BE(4) !== 0x0d0a1a0a) {
    throw new Error(`Not a valid PNG: ${filePath}`);
  }
  let pos = 8;
  let width = 0, height = 0, bitDepth = 0, colorType = 0;
  const idat = [];
  while (pos < buf.length) {
    const len = buf.readUInt32BE(pos);
    const type = buf.toString('ascii', pos + 4, pos + 8);
    const data = buf.subarray(pos + 8, pos + 8 + len);
    if (type === 'IHDR') {
      width = data.readUInt32BE(0);
      height = data.readUInt32BE(4);
      bitDepth = data[8];
      colorType = data[9];
    } else if (type === 'IDAT') {
      idat.push(data);
    } else if (type === 'IEND') {
      break;
    }
    pos += 12 + len;
  }
  if (bitDepth !== 8 || (colorType !== 2 && colorType !== 6)) {
    throw new Error(`Unsupported PNG format (bitDepth=${bitDepth}, colorType=${colorType}) in ${filePath}`);
  }
  const bpp = colorType === 6 ? 4 : 3;
  const stride = width * bpp;
  const raw = zlib.inflateSync(Buffer.concat(idat));
  const out = Buffer.alloc(height * stride);
  const paeth = (a, b, c) => {
    const p = a + b - c;
    const pa = Math.abs(p - a), pb = Math.abs(p - b), pc = Math.abs(p - c);
    return pa <= pb && pa <= pc ? a : pb <= pc ? b : c;
  };
  let rp = 0;
  for (let y = 0; y < height; y++) {
    const filter = raw[rp++];
    const rowOff = y * stride;
    const prevOff = (y - 1) * stride;
    for (let x = 0; x < stride; x++) {
      const v = raw[rp++];
      const a = x >= bpp ? out[rowOff + x - bpp] : 0;
      const b = y > 0 ? out[prevOff + x] : 0;
      const c = x >= bpp && y > 0 ? out[prevOff + x - bpp] : 0;
      if (filter === 0) out[rowOff + x] = v;
      else if (filter === 1) out[rowOff + x] = (v + a) & 255;
      else if (filter === 2) out[rowOff + x] = (v + b) & 255;
      else if (filter === 3) out[rowOff + x] = (v + ((a + b) >> 1)) & 255;
      else if (filter === 4) out[rowOff + x] = (v + paeth(a, b, c)) & 255;
      else throw new Error(`Unknown PNG filter ${filter}`);
    }
  }
  return { width, height, bpp, data: out };
}

function analyze(filePath) {
  const { width, height, bpp, data } = decodePng(filePath);
  const quads = [
    { name: 'TL', x0: 0, x1: width >> 1, y0: 0, y1: height >> 1 },
    { name: 'TR', x0: width >> 1, x1: width, y0: 0, y1: height >> 1 },
    { name: 'BL', x0: 0, x1: width >> 1, y0: height >> 1, y1: height },
    { name: 'BR', x0: width >> 1, x1: width, y0: height >> 1, y1: height },
  ];
  let ok = true;
  console.log(`==> Checking ${filePath} (${width}x${height}, bpp=${bpp})`);
  for (const q of quads) {
    let total = 0, dark = 0, sumLum = 0, sumLum2 = 0;
    const step = 4;
    for (let y = q.y0; y < q.y1; y += step) {
      for (let x = q.x0; x < q.x1; x += step) {
        const i = (y * width + x) * bpp;
        const r = data[i], g = data[i + 1], b = data[i + 2];
        const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        total++;
        if (lum < 12) dark++;
        sumLum += lum;
        sumLum2 += lum * lum;
      }
    }
    const mean = sumLum / Math.max(1, total);
    const std = Math.sqrt(Math.max(0, sumLum2 / Math.max(1, total) - mean * mean));
    const darkRatio = dark / Math.max(1, total);
    const qOk = darkRatio < 0.40 && std > 6;
    if (!qOk) ok = false;
    console.log(`    ${q.name}: meanLum=${mean.toFixed(1)} std=${std.toFixed(1)} darkRatio=${(darkRatio * 100).toFixed(1)}% -> ${qOk ? 'PASS' : 'FAIL'}`);
  }
  return ok;
}

const files = process.argv.slice(2);
if (files.length === 0) {
  console.error('Usage: node verify_android_screenshots.mjs <png...>');
  process.exit(2);
}
let allOk = true;
for (const f of files) {
  if (!analyze(f)) allOk = false;
}
if (!allOk) {
  console.error('ERROR: One or more screenshots failed the quadrant non-black check!');
  process.exit(1);
}
console.log('==> All Android screenshots passed 4-quadrant rendering check!');
