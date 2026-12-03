// UTF-8 helpers for Psychoscript, which has no Buffer, TextEncoder or btoa.
// Luau string lengths and string.sub count bytes, so the memory budgets keep byte units.

function charBytes(code) {
  if (code < 0x80) return 1;
  if (code < 0x800) return 2;
  if (code < 0x10000) return 3;
  return 4;
}

// Byte length of the UTF-8 encoding of `text`.
function byteLength(text) {
  let n = 0;
  for (const ch of String(text)) {
    n += charBytes(ch.codePointAt(0));
  }
  return n;
}

// The UTF-8 bytes of `text` as an array of numbers.
function encode(text) {
  const out = [];
  for (const ch of String(text)) {
    const c = ch.codePointAt(0);
    if (c < 0x80) {
      out.push(c);
    } else if (c < 0x800) {
      out.push(0xc0 | (c >> 6), 0x80 | (c & 0x3f));
    } else if (c < 0x10000) {
      out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
    } else {
      out.push(0xf0 | (c >> 18), 0x80 | ((c >> 12) & 0x3f), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
    }
  }
  return out;
}

// The longest prefix of `text` whose UTF-8 encoding fits in `limit` bytes (never half a character).
function cut(text, limit) {
  let n = 0;
  let out = "";
  for (const ch of String(text)) {
    const size = charBytes(ch.codePointAt(0));
    if (n + size > limit) break;
    n += size;
    out += ch;
  }
  return out;
}

const ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

// Standard base64 of the UTF-8 bytes of `text`.
function base64(text) {
  const bytes = encode(text);
  const parts = [];
  for (let i = 0; i < bytes.length; i += 3) {
    const a = bytes[i];
    const b = bytes[i + 1];
    const c = bytes[i + 2];
    const n = (a << 16) | ((b ?? 0) << 8) | (c ?? 0);
    parts.push(
      ALPHABET[(n >> 18) & 63] +
        ALPHABET[(n >> 12) & 63] +
        (b === undefined ? "=" : ALPHABET[(n >> 6) & 63]) +
        (c === undefined ? "=" : ALPHABET[n & 63]),
    );
  }
  return parts.join("");
}

// Seconds on a monotonic-enough clock (Psychoscript has no `performance`).
function clock() {
  return Date.now() / 1000;
}

module.exports = { byteLength, encode, cut, base64, clock };
