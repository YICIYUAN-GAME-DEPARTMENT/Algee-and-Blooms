import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';

const CRC_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) {
      c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
    }
    table[n] = c >>> 0;
  }
  return table;
})();

function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i++) {
    c = CRC_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}

function makeChunk(type, payload) {
  const typeBuf = Buffer.from(type, 'ascii');
  const lenBuf = Buffer.alloc(4);
  lenBuf.writeUInt32BE(payload.length, 0);
  const crcInput = Buffer.concat([typeBuf, payload]);
  const crcBuf = Buffer.alloc(4);
  crcBuf.writeUInt32BE(crc32(crcInput), 0);
  return Buffer.concat([lenBuf, typeBuf, payload, crcBuf]);
}

function paethPredictor(a, b, c) {
  const p = a + b - c;
  const pa = Math.abs(p - a);
  const pb = Math.abs(p - b);
  const pc = Math.abs(p - c);
  if (pa <= pb && pa <= pc) return a;
  if (pb <= pc) return b;
  return c;
}

export function createImage(width, height, fillRgba = [0, 0, 0, 0]) {
  const data = new Uint8Array(width * height * 4);
  const [r, g, b, a] = fillRgba;
  if (r !== 0 || g !== 0 || b !== 0 || a !== 0) {
    for (let i = 0; i < data.length; i += 4) {
      data[i] = r;
      data[i + 1] = g;
      data[i + 2] = b;
      data[i + 3] = a;
    }
  }
  return { width, height, data };
}

export function readPng(filePath) {
  const buf = fs.readFileSync(filePath);
  const sig = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
  for (let i = 0; i < 8; i++) {
    if (buf[i] !== sig[i]) throw new Error(`Invalid PNG signature: ${filePath}`);
  }

  let width = 0;
  let height = 0;
  let bitDepth = 0;
  let colorType = 0;
  let interlace = 0;
  let plte = null;
  let trns = null;
  const idatChunks = [];

  let offset = 8;
  while (offset + 8 <= buf.length) {
    const len = buf.readUInt32BE(offset);
    const type = buf.toString('ascii', offset + 4, offset + 8);
    const dataStart = offset + 8;
    const dataEnd = dataStart + len;
    if (type === 'IHDR') {
      width = buf.readUInt32BE(dataStart);
      height = buf.readUInt32BE(dataStart + 4);
      bitDepth = buf[dataStart + 8];
      colorType = buf[dataStart + 9];
      interlace = buf[dataStart + 12];
      if (bitDepth !== 8) throw new Error(`Unsupported PNG bitDepth=${bitDepth} in ${filePath}`);
      if (interlace !== 0) throw new Error(`Interlaced PNG not supported: ${filePath}`);
    } else if (type === 'PLTE') {
      plte = buf.subarray(dataStart, dataEnd);
    } else if (type === 'tRNS') {
      trns = buf.subarray(dataStart, dataEnd);
    } else if (type === 'IDAT') {
      idatChunks.push(buf.subarray(dataStart, dataEnd));
    } else if (type === 'IEND') {
      break;
    }
    offset = dataEnd + 4;
  }

  const channels = { 0: 1, 2: 3, 3: 1, 4: 2, 6: 4 }[colorType];
  if (!channels) throw new Error(`Unsupported PNG colorType=${colorType} in ${filePath}`);

  const raw = zlib.inflateSync(Buffer.concat(idatChunks));
  const stride = width * channels;
  const decoded = new Uint8Array(height * stride);

  for (let y = 0; y < height; y++) {
    const rowIn = y * (stride + 1);
    const filter = raw[rowIn];
    const rowOut = y * stride;
    for (let x = 0; x < stride; x++) {
      const val = raw[rowIn + 1 + x];
      const a = x >= channels ? decoded[rowOut + x - channels] : 0;
      const b = y > 0 ? decoded[rowOut - stride + x] : 0;
      const c = (x >= channels && y > 0) ? decoded[rowOut - stride + x - channels] : 0;
      let res = val;
      if (filter === 1) res = (val + a) & 0xff;
      else if (filter === 2) res = (val + b) & 0xff;
      else if (filter === 3) res = (val + ((a + b) >> 1)) & 0xff;
      else if (filter === 4) res = (val + paethPredictor(a, b, c)) & 0xff;
      decoded[rowOut + x] = res;
    }
  }

  const rgba = new Uint8Array(width * height * 4);
  for (let i = 0; i < width * height; i++) {
    const dst = i * 4;
    if (colorType === 6) {
      const src = i * 4;
      rgba[dst] = decoded[src];
      rgba[dst + 1] = decoded[src + 1];
      rgba[dst + 2] = decoded[src + 2];
      rgba[dst + 3] = decoded[src + 3];
    } else if (colorType === 2) {
      const src = i * 3;
      rgba[dst] = decoded[src];
      rgba[dst + 1] = decoded[src + 1];
      rgba[dst + 2] = decoded[src + 2];
      let alpha = 255;
      if (trns && trns.length >= 6) {
        const tr = trns.readUInt16BE(0) & 0xff;
        const tg = trns.readUInt16BE(2) & 0xff;
        const tb = trns.readUInt16BE(4) & 0xff;
        if (rgba[dst] === tr && rgba[dst + 1] === tg && rgba[dst + 2] === tb) alpha = 0;
      }
      rgba[dst + 3] = alpha;
    } else if (colorType === 0) {
      const g = decoded[i];
      rgba[dst] = g;
      rgba[dst + 1] = g;
      rgba[dst + 2] = g;
      let alpha = 255;
      if (trns && trns.length >= 2 && g === (trns.readUInt16BE(0) & 0xff)) alpha = 0;
      rgba[dst + 3] = alpha;
    } else if (colorType === 4) {
      const src = i * 2;
      const g = decoded[src];
      rgba[dst] = g;
      rgba[dst + 1] = g;
      rgba[dst + 2] = g;
      rgba[dst + 3] = decoded[src + 1];
    } else if (colorType === 3) {
      if (!plte) throw new Error(`Indexed PNG missing PLTE: ${filePath}`);
      const idx = decoded[i];
      rgba[dst] = plte[idx * 3] ?? 0;
      rgba[dst + 1] = plte[idx * 3 + 1] ?? 0;
      rgba[dst + 2] = plte[idx * 3 + 2] ?? 0;
      rgba[dst + 3] = trns && idx < trns.length ? trns[idx] : 255;
    }
  }
  return { width, height, data: rgba };
}

export function writePng(filePath, width, height, data) {
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  const sig = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(width, 0);
  ihdr.writeUInt32BE(height, 4);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 6; // RGBA
  ihdr[10] = 0;
  ihdr[11] = 0;
  ihdr[12] = 0;

  const stride = width * 4;
  const raw = Buffer.alloc(height * (stride + 1));
  for (let y = 0; y < height; y++) {
    const rowOut = y * (stride + 1);
    raw[rowOut] = 0; // filter None
    Buffer.from(data.buffer, data.byteOffset + y * stride, stride).copy(raw, rowOut + 1);
  }
  const compressed = zlib.deflateSync(raw, { level: 9 });
  const out = Buffer.concat([
    sig,
    makeChunk('IHDR', ihdr),
    makeChunk('IDAT', compressed),
    makeChunk('IEND', Buffer.alloc(0)),
  ]);
  fs.writeFileSync(filePath, out);
}

export function upscaleNearest(img, factor) {
  const newW = img.width * factor;
  const newH = img.height * factor;
  const out = new Uint8Array(newW * newH * 4);
  for (let y = 0; y < newH; y++) {
    const sy = Math.floor(y / factor);
    for (let x = 0; x < newW; x++) {
      const sx = Math.floor(x / factor);
      const s = (sy * img.width + sx) * 4;
      const d = (y * newW + x) * 4;
      out[d] = img.data[s];
      out[d + 1] = img.data[s + 1];
      out[d + 2] = img.data[s + 2];
      out[d + 3] = img.data[s + 3];
    }
  }
  return { width: newW, height: newH, data: out };
}

export function resizeBilinear(img, newW, newH) {
  if (img.width === newW && img.height === newH) {
    return { width: newW, height: newH, data: new Uint8Array(img.data) };
  }
  const out = new Uint8Array(newW * newH * 4);
  const scaleX = img.width / newW;
  const scaleY = img.height / newH;
  for (let y = 0; y < newH; y++) {
    const fy = (y + 0.5) * scaleY - 0.5;
    const y0 = Math.max(0, Math.min(img.height - 1, Math.floor(fy)));
    const y1 = Math.max(0, Math.min(img.height - 1, y0 + 1));
    const wy = Math.max(0, Math.min(1, fy - y0));
    for (let x = 0; x < newW; x++) {
      const fx = (x + 0.5) * scaleX - 0.5;
      const x0 = Math.max(0, Math.min(img.width - 1, Math.floor(fx)));
      const x1 = Math.max(0, Math.min(img.width - 1, x0 + 1));
      const wx = Math.max(0, Math.min(1, fx - x0));

      const i00 = (y0 * img.width + x0) * 4;
      const i10 = (y0 * img.width + x1) * 4;
      const i01 = (y1 * img.width + x0) * 4;
      const i11 = (y1 * img.width + x1) * 4;

      const a00 = img.data[i00 + 3] / 255;
      const a10 = img.data[i10 + 3] / 255;
      const a01 = img.data[i01 + 3] / 255;
      const a11 = img.data[i11 + 3] / 255;

      const w00 = (1 - wx) * (1 - wy);
      const w10 = wx * (1 - wy);
      const w01 = (1 - wx) * wy;
      const w11 = wx * wy;

      const alpha = w00 * a00 + w10 * a10 + w01 * a01 + w11 * a11;
      const d = (y * newW + x) * 4;
      if (alpha <= 1e-6) {
        out[d] = out[d + 1] = out[d + 2] = out[d + 3] = 0;
      } else {
        for (let c = 0; c < 3; c++) {
          const premul =
            w00 * a00 * img.data[i00 + c] +
            w10 * a10 * img.data[i10 + c] +
            w01 * a01 * img.data[i01 + c] +
            w11 * a11 * img.data[i11 + c];
          out[d + c] = Math.round(Math.max(0, Math.min(255, premul / alpha)));
        }
        out[d + 3] = Math.round(Math.max(0, Math.min(255, alpha * 255)));
      }
    }
  }
  return { width: newW, height: newH, data: out };
}

export function crop(img, sx, sy, sw, sh) {
  const out = createImage(sw, sh, [0, 0, 0, 0]);
  for (let y = 0; y < sh; y++) {
    const iy = sy + y;
    if (iy < 0 || iy >= img.height) continue;
    for (let x = 0; x < sw; x++) {
      const ix = sx + x;
      if (ix < 0 || ix >= img.width) continue;
      const s = (iy * img.width + ix) * 4;
      const d = (y * sw + x) * 4;
      out.data[d] = img.data[s];
      out.data[d + 1] = img.data[s + 1];
      out.data[d + 2] = img.data[s + 2];
      out.data[d + 3] = img.data[s + 3];
    }
  }
  return out;
}

export function blitAlpha(dst, src, dx, dy) {
  for (let y = 0; y < src.height; y++) {
    const ty = dy + y;
    if (ty < 0 || ty >= dst.height) continue;
    for (let x = 0; x < src.width; x++) {
      const tx = dx + x;
      if (tx < 0 || tx >= dst.width) continue;
      const s = (y * src.width + x) * 4;
      const sa = src.data[s + 3] / 255;
      if (sa <= 0) continue;
      const d = (ty * dst.width + tx) * 4;
      const da = dst.data[d + 3] / 255;
      const outA = sa + da * (1 - sa);
      if (outA <= 1e-6) continue;
      for (let c = 0; c < 3; c++) {
        dst.data[d + c] = Math.round(
          (src.data[s + c] * sa + dst.data[d + c] * da * (1 - sa)) / outA
        );
      }
      dst.data[d + 3] = Math.round(outA * 255);
    }
  }
}

export function blendPixel(img, x, y, r, g, b, a01) {
  if (x < 0 || y < 0 || x >= img.width || y >= img.height || a01 <= 0) return;
  const idx = (y * img.width + x) * 4;
  const sa = Math.min(1, Math.max(0, a01));
  const da = img.data[idx + 3] / 255;
  const outA = sa + da * (1 - sa);
  if (outA <= 1e-6) return;
  img.data[idx] = Math.round((r * sa + img.data[idx] * da * (1 - sa)) / outA);
  img.data[idx + 1] = Math.round((g * sa + img.data[idx + 1] * da * (1 - sa)) / outA);
  img.data[idx + 2] = Math.round((b * sa + img.data[idx + 2] * da * (1 - sa)) / outA);
  img.data[idx + 3] = Math.round(outA * 255);
}

export function floodRemoveWhiteBg(img, threshold = 242, feather = 18) {
  const { width: w, height: h } = img;
  const out = { width: w, height: h, data: new Uint8Array(img.data) };
  const total = w * h;
  const visited = new Uint8Array(total);
  const bg = new Uint8Array(total);
  const queue = new Int32Array(total);
  let head = 0;
  let tail = 0;

  const isBgCandidate = (idx) => {
    const p = idx * 4;
    if (out.data[p + 3] <= 10) return true;
    return out.data[p] >= threshold && out.data[p + 1] >= threshold && out.data[p + 2] >= threshold;
  };

  const tryPush = (x, y) => {
    if (x < 0 || y < 0 || x >= w || y >= h) return;
    const idx = y * w + x;
    if (visited[idx] || !isBgCandidate(idx)) return;
    visited[idx] = 1;
    bg[idx] = 1;
    queue[tail++] = idx;
  };

  for (let x = 0; x < w; x++) {
    tryPush(x, 0);
    tryPush(x, h - 1);
  }
  for (let y = 1; y < h - 1; y++) {
    tryPush(0, y);
    tryPush(w - 1, y);
  }

  while (head < tail) {
    const idx = queue[head++];
    const x = idx % w;
    const y = (idx / w) | 0;
    tryPush(x - 1, y);
    tryPush(x + 1, y);
    tryPush(x, y - 1);
    tryPush(x, y + 1);
  }

  for (let idx = 0; idx < total; idx++) {
    if (bg[idx]) {
      out.data[idx * 4 + 3] = 0;
    }
  }

  if (feather > 0) {
    const softMin = Math.max(0, threshold - feather);
    for (let y = 1; y < h - 1; y++) {
      for (let x = 1; x < w - 1; x++) {
        const idx = y * w + x;
        if (bg[idx]) continue;
        const nearBg =
          bg[idx - 1] || bg[idx + 1] || bg[idx - w] || bg[idx + w];
        if (!nearBg) continue;
        const p = idx * 4;
        const minCh = Math.min(out.data[p], out.data[p + 1], out.data[p + 2]);
        if (minCh >= softMin) {
          const t = Math.min(1, Math.max(0, (threshold - minCh) / Math.max(1, feather)));
          out.data[p + 3] = Math.round(out.data[p + 3] * t);
        }
      }
    }
  }
  return out;
}

/**
 * Downsamples an image using a true area-averaged premultiplied-alpha box filter
 * integrating exact fractional source pixel coverage [sx0, sx1] x [sy0, sy1].
 * Falls back to resizeBilinear when upsampling (newW >= img.width && newH >= img.height).
 */
export function resizeBoxArea(img, newW, newH) {
  if (newW >= img.width && newH >= img.height) {
    return resizeBilinear(img, newW, newH);
  }
  const srcW = img.width;
  const srcH = img.height;
  const src = img.data;
  const out = new Uint8Array(newW * newH * 4);
  const scaleX = srcW / newW;
  const scaleY = srcH / newH;

  for (let y = 0; y < newH; y++) {
    const sy0 = y * scaleY;
    const sy1 = (y + 1) * scaleY;
    const iyStart = Math.max(0, Math.floor(sy0));
    const iyEnd = Math.min(srcH - 1, Math.floor(sy1));

    for (let x = 0; x < newW; x++) {
      const sx0 = x * scaleX;
      const sx1 = (x + 1) * scaleX;
      const ixStart = Math.max(0, Math.floor(sx0));
      const ixEnd = Math.min(srcW - 1, Math.floor(sx1));

      let sumR = 0;
      let sumG = 0;
      let sumB = 0;
      let sumA = 0;
      let areaSum = 0;

      for (let iy = iyStart; iy <= iyEnd; iy++) {
        const oy = Math.min(sy1, iy + 1) - Math.max(sy0, iy);
        if (oy <= 0) continue;
        const rowOff = iy * srcW;

        for (let ix = ixStart; ix <= ixEnd; ix++) {
          const ox = Math.min(sx1, ix + 1) - Math.max(sx0, ix);
          if (ox <= 0) continue;
          const w = ox * oy;
          const p = (rowOff + ix) * 4;
          const a = src[p + 3] / 255;
          areaSum += w;
          if (a > 0) {
            const wa = w * a;
            sumA += wa;
            sumR += wa * src[p];
            sumG += wa * src[p + 1];
            sumB += wa * src[p + 2];
          }
        }
      }

      const d = (y * newW + x) * 4;
      const alpha = areaSum > 0 ? sumA / areaSum : 0;
      if (alpha <= 1e-6) {
        out[d] = 0;
        out[d + 1] = 0;
        out[d + 2] = 0;
        out[d + 3] = 0;
      } else {
        out[d] = Math.round(Math.max(0, Math.min(255, sumR / sumA)));
        out[d + 1] = Math.round(Math.max(0, Math.min(255, sumG / sumA)));
        out[d + 2] = Math.round(Math.max(0, Math.min(255, sumB / sumA)));
        out[d + 3] = Math.round(Math.max(0, Math.min(255, alpha * 255)));
      }
    }
  }
  return { width: newW, height: newH, data: out };
}

/**
 * Un-premultiplies white background contamination from semi-transparent edge pixels,
 * drops stray low-alpha dust, and blends residual high-brightness fringe pixels
 * bordering transparency toward the local opaque neighborhood average (or inkRgb fallback).
 */
export function decontaminateEdges(
  img,
  {
    inkRgb = [40, 48, 46],
    bgRgb = [255, 255, 255],
    alphaLow = 14,
    alphaHigh = 245,
    pullStrength = 0.72,
  } = {}
) {
  const w = img.width;
  const h = img.height;
  const data = new Uint8Array(img.data);

  // Pass 1: Drop stray dust and un-premultiply background contamination on semi-transparent edges.
  for (let i = 0; i < w * h; i++) {
    const p = i * 4;
    const a = data[p + 3];
    if (a === 0) continue;
    if (a <= alphaLow) {
      data[p] = 0;
      data[p + 1] = 0;
      data[p + 2] = 0;
      data[p + 3] = 0;
    } else if (a < alphaHigh) {
      const af = a / 255;
      for (let c = 0; c < 3; c++) {
        const recovered = (data[p + c] - (1 - af) * bgRgb[c]) / af;
        data[p + c] = Math.round(Math.max(0, Math.min(255, recovered)));
      }
    }
  }

  // Pass 2: Identify residual high-brightness fringe pixels bordering transparency.
  const isBrightFringe = (p) => {
    const minCh = Math.min(data[p], data[p + 1], data[p + 2]);
    const luma = 0.2126 * data[p] + 0.7152 * data[p + 1] + 0.0722 * data[p + 2];
    return minCh >= 180 && luma >= 190;
  };

  const targets = [];
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const p = (y * w + x) * 4;
      const a = data[p + 3];
      if (a === 0) continue;

      let bordersTransparent = false;
      for (let dy = -1; dy <= 1 && !bordersTransparent; dy++) {
        for (let dx = -1; dx <= 1; dx++) {
          if (dx === 0 && dy === 0) continue;
          const nx = x + dx;
          const ny = y + dy;
          if (nx < 0 || ny < 0 || nx >= w || ny >= h) {
            bordersTransparent = true;
            break;
          }
          if (data[(ny * w + nx) * 4 + 3] === 0) {
            bordersTransparent = true;
            break;
          }
        }
      }
      if (!bordersTransparent) continue;
      if (!isBrightFringe(p)) continue;

      // Average nearby fully opaque non-fringe pixels in a 5x5 neighborhood.
      let sumR = 0;
      let sumG = 0;
      let sumB = 0;
      let count = 0;
      for (let dy = -2; dy <= 2; dy++) {
        const ny = y + dy;
        if (ny < 0 || ny >= h) continue;
        for (let dx = -2; dx <= 2; dx++) {
          if (dx === 0 && dy === 0) continue;
          const nx = x + dx;
          if (nx < 0 || nx >= w) continue;
          const np = (ny * w + nx) * 4;
          if (data[np + 3] >= alphaHigh && !isBrightFringe(np)) {
            sumR += data[np];
            sumG += data[np + 1];
            sumB += data[np + 2];
            count++;
          }
        }
      }

      const refRgb = count > 0 ? [sumR / count, sumG / count, sumB / count] : inkRgb;
      targets.push([p, refRgb]);
    }
  }

  for (const [p, refRgb] of targets) {
    for (let c = 0; c < 3; c++) {
      const blended = data[p + c] * (1 - pullStrength) + refRgb[c] * pullStrength;
      data[p + c] = Math.round(Math.max(0, Math.min(255, blended)));
    }
  }

  return { width: w, height: h, data };
}

/**
 * Computes Rec.709 luminance (0..100%) statistics over opaque pixels (a >= 128)
 * and validates against Route B §2.3 D.2 value hierarchy rules.
 * Note: For `floor`, `internalContrastPct` is measured as `stdPct` (Rec.709 luminance std dev).
 */
export function analyzeValueHierarchy(img, category = 'floor') {
  const validCategories = ['backdrop', 'obstacle', 'floor', 'entity'];
  if (!validCategories.includes(category)) {
    throw new Error(`Unknown value hierarchy category "${category}". Expected one of: ${validCategories.join(', ')}`);
  }

  const targetRanges = {
    backdrop: 'mean 20-35%',
    obstacle: 'mean 30-45%',
    floor: 'mean 65-75%, internalContrastPct (stdPct) < 12%',
    entity: 'dynamic range in 20-95% (p10<=35% & p90>=70%, or dynamicRangePct>=35%)',
  };

  const data = img.data;
  const totalPixels = img.width * img.height;
  const lums = [];
  let sum = 0;

  for (let i = 0; i < totalPixels; i++) {
    const p = i * 4;
    if (data[p + 3] < 128) continue;
    const lumPct = ((0.2126 * data[p] + 0.7152 * data[p + 1] + 0.0722 * data[p + 2]) / 255) * 100;
    lums.push(lumPct);
    sum += lumPct;
  }

  const count = lums.length;
  if (count === 0) {
    return {
      count: 0,
      meanPct: 0,
      stdPct: 0,
      p10Pct: 0,
      p50Pct: 0,
      p90Pct: 0,
      dynamicRangePct: 0,
      internalContrastPct: 0,
      category,
      targetRange: targetRanges[category],
      pass: false,
      issues: ['No opaque pixels (a >= 128) found'],
    };
  }

  const meanPct = sum / count;
  let sqDiffSum = 0;
  for (let i = 0; i < count; i++) {
    const d = lums[i] - meanPct;
    sqDiffSum += d * d;
  }
  const stdPct = Math.sqrt(sqDiffSum / count);
  // Documented: floor internalContrastPct is represented by Rec.709 luminance standard deviation (stdPct).
  const internalContrastPct = stdPct;

  lums.sort((a, b) => a - b);
  const quantile = (q) => lums[Math.min(count - 1, Math.max(0, Math.floor((count - 1) * q)))];
  const p10Pct = quantile(0.10);
  const p50Pct = quantile(0.50);
  const p90Pct = quantile(0.90);
  const dynamicRangePct = p90Pct - p10Pct;

  const issues = [];
  if (category === 'backdrop') {
    if (meanPct < 20 || meanPct > 35) {
      issues.push(`backdrop meanPct ${meanPct.toFixed(1)}% outside 20-35%`);
    }
  } else if (category === 'obstacle') {
    if (meanPct < 30 || meanPct > 45) {
      issues.push(`obstacle meanPct ${meanPct.toFixed(1)}% outside 30-45%`);
    }
  } else if (category === 'floor') {
    if (meanPct < 65 || meanPct > 75) {
      issues.push(`floor meanPct ${meanPct.toFixed(1)}% outside 65-75%`);
    }
    if (internalContrastPct >= 12) {
      issues.push(`floor internalContrastPct (stdPct) ${internalContrastPct.toFixed(1)}% >= 12%`);
    }
  } else if (category === 'entity') {
    const spansHighContrast = (p10Pct <= 35 && p90Pct >= 70) || dynamicRangePct >= 35;
    if (!spansHighContrast) {
      issues.push(
        `entity dynamic range insufficient (p10=${p10Pct.toFixed(1)}%, p90=${p90Pct.toFixed(1)}%, range=${dynamicRangePct.toFixed(1)}%)`
      );
    }
    if (meanPct < 15 || meanPct > 95) {
      issues.push(`entity meanPct ${meanPct.toFixed(1)}% extreme (expected balanced contrast within 20-95%)`);
    }
  }

  return {
    count,
    meanPct,
    stdPct,
    p10Pct,
    p50Pct,
    p90Pct,
    dynamicRangePct,
    internalContrastPct,
    category,
    targetRange: targetRanges[category],
    pass: issues.length === 0,
    issues,
  };
}

/**
 * 0-quota post-adjustment helper gently shifting opaque/visible pixels toward
 * targetMeanPct and scaling luminance contrast around the current mean while
 * preserving hue and alpha.
 */
export function adjustLuminanceContrast(img, { targetMeanPct = null, contrastScale = 1.0 } = {}) {
  const out = new Uint8Array(img.data);
  const totalPixels = img.width * img.height;

  let lumSum = 0;
  let opaqueCount = 0;
  for (let i = 0; i < totalPixels; i++) {
    const p = i * 4;
    if (out[p + 3] < 128) continue;
    lumSum += ((0.2126 * out[p] + 0.7152 * out[p + 1] + 0.0722 * out[p + 2]) / 255) * 100;
    opaqueCount++;
  }
  if (opaqueCount === 0) {
    for (let i = 0; i < totalPixels; i++) {
      const p = i * 4;
      if (out[p + 3] === 0) continue;
      lumSum += ((0.2126 * out[p] + 0.7152 * out[p + 1] + 0.0722 * out[p + 2]) / 255) * 100;
      opaqueCount++;
    }
  }
  if (opaqueCount === 0) {
    return { width: img.width, height: img.height, data: out };
  }

  const currentMean = lumSum / opaqueCount;
  const effectiveTarget = targetMeanPct !== null && targetMeanPct !== undefined ? targetMeanPct : currentMean;

  for (let i = 0; i < totalPixels; i++) {
    const p = i * 4;
    if (out[p + 3] === 0) continue;
    const r = out[p];
    const g = out[p + 1];
    const b = out[p + 2];
    const yPct = ((0.2126 * r + 0.7152 * g + 0.0722 * b) / 255) * 100;
    const newYPct = Math.max(0, Math.min(100, effectiveTarget + (yPct - currentMean) * contrastScale));

    if (yPct <= 1e-4) {
      const gray = Math.round(Math.max(0, Math.min(255, newYPct * 2.55)));
      out[p] = gray;
      out[p + 1] = gray;
      out[p + 2] = gray;
      continue;
    }

    const ratio = newYPct / yPct;
    let nr = r * ratio;
    let ng = g * ratio;
    let nb = b * ratio;
    const maxCh = Math.max(nr, ng, nb);
    if (maxCh > 255) {
      const l = newYPct * 2.55;
      const denom = maxCh - l;
      const t = denom > 1e-6 ? Math.max(0, Math.min(1, (255 - l) / denom)) : 0;
      nr = l + t * (nr - l);
      ng = l + t * (ng - l);
      nb = l + t * (nb - l);
    }
    out[p] = Math.round(Math.max(0, Math.min(255, nr)));
    out[p + 1] = Math.round(Math.max(0, Math.min(255, ng)));
    out[p + 2] = Math.round(Math.max(0, Math.min(255, nb)));
  }

  return { width: img.width, height: img.height, data: out };
}

/**
 * Extracts #45D8E8 bioluminescent cyan emissive regions into a clean RGBA
 * grayscale mask (R=G=B=intensity, A=intensity).
 */
export function extractEmissiveMask(
  img,
  {
    targetHue = 186,
    hueTol = 28,
    minSat = 0.28,
    minVal = 0.35,
    minAlpha = 32,
  } = {}
) {
  const totalPixels = img.width * img.height;
  const src = img.data;
  const out = new Uint8Array(totalPixels * 4);

  for (let i = 0; i < totalPixels; i++) {
    const p = i * 4;
    const a = src[p + 3];
    if (a < minAlpha) continue;

    const r = src[p] / 255;
    const g = src[p + 1] / 255;
    const b = src[p + 2] / 255;
    const maxC = Math.max(r, g, b);
    const minC = Math.min(r, g, b);
    const delta = maxC - minC;

    const val = maxC;
    const sat = maxC > 1e-6 ? delta / maxC : 0;
    if (val < minVal || sat < minSat || delta <= 1e-6) continue;

    let hue = 0;
    if (maxC === r) {
      hue = 60 * (((g - b) / delta) % 6);
    } else if (maxC === g) {
      hue = 60 * ((b - r) / delta + 2);
    } else {
      hue = 60 * ((r - g) / delta + 4);
    }
    if (hue < 0) hue += 360;

    let dH = Math.abs(hue - targetHue);
    if (dH > 180) dH = 360 - dH;
    if (dH > hueTol) continue;

    const hueWeight = 1 - Math.pow(dH / hueTol, 2);
    const satWeight = Math.min(1, (sat - minSat) / Math.max(0.05, 0.60 - minSat));
    const valWeight = Math.min(1, (val - minVal) / Math.max(0.05, 0.85 - minVal));
    const alphaWeight = a / 255;
    const intensity = Math.round(Math.max(0, Math.min(255, 255 * hueWeight * satWeight * valWeight * alphaWeight)));

    out[p] = intensity;
    out[p + 1] = intensity;
    out[p + 2] = intensity;
    out[p + 3] = intensity;
  }

  return { width: img.width, height: img.height, data: out };
}
