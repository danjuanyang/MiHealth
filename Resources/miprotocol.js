/*
 * Minimal Web API polyfills for Apple JavaScriptCore.framework on iOS.
 * JavaScriptCore provides ECMAScript built-ins only; the miband-pulse protocol
 * bundle additionally needs TextEncoder/TextDecoder, URL, URLSearchParams,
 * setTimeout/clearTimeout and crypto.getRandomValues (the latter two are injected
 * by Swift before this banner runs).
 * This file is prepended as an esbuild JS banner so it executes before any module.
 */
(function () {
  var g = globalThis;

  function utf8Encode(input) {
    var s = String(input == null ? '' : input);
    var out = [];
    for (var i = 0; i < s.length; i++) {
      var c = s.charCodeAt(i);
      if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length) {
        var next = s.charCodeAt(i + 1);
        if (next >= 0xdc00 && next <= 0xdfff) {
          c = 0x10000 + ((c - 0xd800) << 10) + (next - 0xdc00);
          i++;
        }
      }
      if (c < 0x80) out.push(c);
      else if (c < 0x800) out.push(0xc0 | (c >> 6), 0x80 | (c & 0x3f));
      else if (c < 0x10000) out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
      else out.push(0xf0 | (c >> 18), 0x80 | ((c >> 12) & 0x3f), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
    }
    return new Uint8Array(out);
  }

  if (typeof g.TextEncoder === 'undefined') {
    g.TextEncoder = function TextEncoderPolyfill() {};
    g.TextEncoder.prototype.encode = function (input) { return utf8Encode(input); };
    g.TextEncoder.prototype.encodeInto = function (input, dest) {
      var bytes = utf8Encode(input);
      dest.set(bytes, 0);
      return { read: String(input).length, written: bytes.length };
    };
  }

  if (typeof g.TextDecoder === 'undefined') {
    g.TextDecoder = function TextDecoderPolyfill() {};
    g.TextDecoder.prototype.decode = function (input) {
      if (input == null) return '';
      var bytes = input instanceof Uint8Array ? input : new Uint8Array(input);
      var pct = '';
      for (var i = 0; i < bytes.length; i++) {
        pct += '%' + (bytes[i] < 16 ? '0' : '') + bytes[i].toString(16);
      }
      try {
        return decodeURIComponent(pct);
      } catch (_) {
        var s = '';
        for (var j = 0; j < bytes.length; j++) {
          s += bytes[j] < 0x80 ? String.fromCharCode(bytes[j]) : '\ufffd';
        }
        return s;
      }
    };
  }

  function formEncode(s) {
    return encodeURIComponent(String(s)).replace(/[!'()*]/g, function (c) {
      return '%' + c.charCodeAt(0).toString(16).toUpperCase();
    });
  }
  function formDecode(s) {
    try { return decodeURIComponent(String(s).replace(/\+/g, ' ')); }
    catch (_) { return String(s); }
  }

  if (typeof g.URLSearchParams === 'undefined') {
    g.URLSearchParams = function URLSearchParamsPolyfill(init) {
      this._pairs = [];
      if (typeof init === 'string') {
        var q = init.charAt(0) === '?' ? init.slice(1) : init;
        var parts = q.split('&');
        for (var i = 0; i < parts.length; i++) {
          if (!parts[i]) continue;
          var idx = parts[i].indexOf('=');
          var k = idx < 0 ? parts[i] : parts[i].slice(0, idx);
          var v = idx < 0 ? '' : parts[i].slice(idx + 1);
          this._pairs.push([formDecode(k), formDecode(v)]);
        }
      } else if (init && typeof init === 'object') {
        for (var key in init) {
          if (Object.prototype.hasOwnProperty.call(init, key)) {
            this._pairs.push([String(key), String(init[key])]);
          }
        }
      }
    };
    var p = g.URLSearchParams.prototype;
    p.append = function (k, v) { this._pairs.push([String(k), String(v)]); };
    p.set = function (k, v) {
      var key = String(k), val = String(v);
      for (var i = 0; i < this._pairs.length; i++) {
        if (this._pairs[i][0] === key) { this._pairs[i][1] = val; return; }
      }
      this._pairs.push([key, val]);
    };
    p.get = function (k) {
      var key = String(k);
      for (var i = 0; i < this._pairs.length; i++) {
        if (this._pairs[i][0] === key) return this._pairs[i][1];
      }
      return null;
    };
    p.has = function (k) { return this.get(k) !== null; };
    p.delete = function (k) {
      var key = String(k);
      this._pairs = this._pairs.filter(function (pair) { return pair[0] !== key; });
    };
    p.toString = function () {
      return this._pairs.map(function (pair) { return formEncode(pair[0]) + '=' + formEncode(pair[1]); }).join('&');
    };
  }

  if (typeof g.URL === 'undefined') {
    g.URL = function URLPolyfill(input, base) {
      var s = String(input);
      if (base && !/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(s)) {
        var b = new g.URL(base);
        if (s.slice(0, 2) === '//') s = b.protocol + s;
        else if (s.charAt(0) === '/') s = b.protocol + '//' + b.host + s;
        else s = b.protocol + '//' + b.host + b.pathname.replace(/[^/]*$/, '') + s;
      }
      var m = /^([a-zA-Z][a-zA-Z0-9+.-]*):\/\/([^/?#]*)([^?#]*)(?:\?([^#]*))?(?:#(.*))?$/.exec(s);
      if (!m) throw new Error('Invalid URL: ' + s);
      this.protocol = m[1].toLowerCase() + ':';
      this.host = m[2];
      this.hostname = m[2].replace(/:\d+$/, '');
      var portMatch = /:(\d+)$/.exec(m[2]);
      this.port = portMatch ? portMatch[1] : '';
      this.pathname = m[3] || '/';
      this.search = m[4] != null ? '?' + m[4] : '';
      this.hash = m[5] != null ? '#' + m[5] : '';
      this.origin = this.protocol + '//' + this.host;
      this.searchParams = new g.URLSearchParams(this.search);
    };
    g.URL.prototype.toString = function () {
      return this.protocol + '//' + this.host + this.pathname + this.search + this.hash;
    };
  }

  // Swift injects setTimeout/clearTimeout/crypto on the same JSContext before this banner.
  if (typeof g.setTimeout === 'undefined') {
    g.setTimeout = function () { throw new Error('setTimeout must be injected by Swift'); };
  }
  if (typeof g.clearTimeout === 'undefined') {
    g.clearTimeout = function () {};
  }

  // Adapt Swift's callback-style __miNativeRequest into the MiHttpTransport.request Promise contract.
  if (typeof g.__miNativeRequest === 'function' && typeof g.__miTransport === 'undefined') {
    g.__miTransport = {
      request: function (req) {
        return new Promise(function (resolve, reject) {
          g.__miNativeRequest(
            JSON.stringify(req),
            function (respJson) { resolve(JSON.parse(respJson)); },
            function (errMsg) { reject(new Error(String(errMsg))); }
          );
        });
      }
    };
  }
})();

(() => {
  var __defProp = Object.defineProperty;
  var __defNormalProp = (obj, key, value) => key in obj ? __defProp(obj, key, { enumerable: true, configurable: true, writable: true, value }) : obj[key] = value;
  var __publicField = (obj, key, value) => __defNormalProp(obj, typeof key !== "symbol" ? key + "" : key, value);

  // ../参考项目/miband-pulse/packages/core/src/miclient/crypto.ts
  var textEncoder = new TextEncoder();
  var textDecoder = new TextDecoder();
  var BASE64_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  var BASE64_LOOKUP = new Int16Array(256).fill(-1);
  for (let i = 0; i < BASE64_CHARS.length; i++) {
    BASE64_LOOKUP[BASE64_CHARS.charCodeAt(i)] = i;
  }
  function utf8ToBytes(input) {
    return textEncoder.encode(input);
  }
  function bytesToUtf8(bytes) {
    return textDecoder.decode(bytes);
  }
  function bytesToHex(bytes) {
    let out = "";
    for (let i = 0; i < bytes.length; i++) {
      out += bytes[i].toString(16).padStart(2, "0");
    }
    return out;
  }
  function concatBytes(...chunks) {
    let total = 0;
    for (const c of chunks) total += c.length;
    const out = new Uint8Array(total);
    let offset = 0;
    for (const c of chunks) {
      out.set(c, offset);
      offset += c.length;
    }
    return out;
  }
  var HAS_NODE_BUFFER = typeof Buffer !== "undefined" && typeof Buffer.from === "function";
  var STRICT_BASE64_RE = /^[A-Za-z0-9+/]*={0,2}$/;
  function bytesToBase64(bytes) {
    if (HAS_NODE_BUFFER) {
      return Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength).toString("base64");
    }
    let out = "";
    const len = bytes.length;
    for (let i = 0; i < len; i += 3) {
      const b0 = bytes[i];
      const b1 = i + 1 < len ? bytes[i + 1] : 0;
      const b2 = i + 2 < len ? bytes[i + 2] : 0;
      const triple = b0 << 16 | b1 << 8 | b2;
      out += BASE64_CHARS[triple >>> 18 & 63];
      out += BASE64_CHARS[triple >>> 12 & 63];
      out += i + 1 < len ? BASE64_CHARS[triple >>> 6 & 63] : "=";
      out += i + 2 < len ? BASE64_CHARS[triple & 63] : "=";
    }
    return out;
  }
  function base64ToBytes(b64) {
    const cleaned = b64.replace(/\s+/g, "");
    if (cleaned.length === 0) return new Uint8Array(0);
    let pad = 0;
    if (cleaned.endsWith("==")) pad = 2;
    else if (cleaned.endsWith("=")) pad = 1;
    const usableLen = cleaned.length - pad;
    if (usableLen === 0 || usableLen % 4 === 1) {
      throw new Error("Invalid Base64 length");
    }
    if (pad > 0 && (cleaned.length % 4 !== 0 || usableLen < 2)) {
      throw new Error("Invalid Base64 padding");
    }
    if (HAS_NODE_BUFFER) {
      if (!STRICT_BASE64_RE.test(cleaned)) {
        throw new Error("Invalid Base64 character");
      }
      const buf = Buffer.from(cleaned, "base64");
      return new Uint8Array(buf.buffer, buf.byteOffset, buf.byteLength);
    }
    const outLen = Math.floor(usableLen * 3 / 4);
    const out = new Uint8Array(outLen);
    let bitBuf = 0;
    let bitCount = 0;
    let outIdx = 0;
    for (let i = 0; i < usableLen; i++) {
      const code = cleaned.charCodeAt(i);
      const val = code < 256 ? BASE64_LOOKUP[code] : -1;
      if (val < 0) {
        throw new Error(`Invalid Base64 character at index ${i}`);
      }
      bitBuf = bitBuf << 6 | val;
      bitCount += 6;
      if (bitCount >= 8) {
        bitCount -= 8;
        if (outIdx < out.length) {
          out[outIdx++] = bitBuf >>> bitCount & 255;
        }
      }
    }
    return out;
  }
  function randomBytes(length) {
    const out = new Uint8Array(length);
    globalThis.crypto.getRandomValues(out);
    return out;
  }
  function toBytes(input) {
    return typeof input === "string" ? utf8ToBytes(input) : input;
  }
  function rotl32(x, n) {
    return (x << n | x >>> 32 - n) >>> 0;
  }
  function rotr32(x, n) {
    return (x >>> n | x << 32 - n) >>> 0;
  }
  function sha1(input) {
    const data = toBytes(input);
    const len = data.length;
    const bitLenHi = Math.floor(len / 536870912);
    const bitLenLo = len << 3 >>> 0;
    const paddedLen = len + 9 + 63 >> 6 << 6;
    const buf = new Uint8Array(paddedLen);
    buf.set(data);
    buf[len] = 128;
    const view = new DataView(buf.buffer);
    view.setUint32(paddedLen - 8, bitLenHi, false);
    view.setUint32(paddedLen - 4, bitLenLo, false);
    let h0 = 1732584193;
    let h1 = 4023233417;
    let h2 = 2562383102;
    let h3 = 271733878;
    let h4 = 3285377520;
    const w = new Uint32Array(80);
    for (let offset = 0; offset < paddedLen; offset += 64) {
      for (let i = 0; i < 16; i++) {
        w[i] = view.getUint32(offset + i * 4, false);
      }
      for (let i = 16; i < 80; i++) {
        w[i] = rotl32(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
      }
      let a = h0;
      let b = h1;
      let c = h2;
      let d = h3;
      let e = h4;
      for (let i = 0; i < 80; i++) {
        let f;
        let k;
        if (i < 20) {
          f = b & c | ~b & d;
          k = 1518500249;
        } else if (i < 40) {
          f = b ^ c ^ d;
          k = 1859775393;
        } else if (i < 60) {
          f = b & c | b & d | c & d;
          k = 2400959708;
        } else {
          f = b ^ c ^ d;
          k = 3395469782;
        }
        const temp = rotl32(a, 5) + f + e + k + w[i] >>> 0;
        e = d;
        d = c;
        c = rotl32(b, 30);
        b = a;
        a = temp;
      }
      h0 = h0 + a >>> 0;
      h1 = h1 + b >>> 0;
      h2 = h2 + c >>> 0;
      h3 = h3 + d >>> 0;
      h4 = h4 + e >>> 0;
    }
    const out = new Uint8Array(20);
    const outView = new DataView(out.buffer);
    outView.setUint32(0, h0, false);
    outView.setUint32(4, h1, false);
    outView.setUint32(8, h2, false);
    outView.setUint32(12, h3, false);
    outView.setUint32(16, h4, false);
    return out;
  }
  var SHA256_K = new Uint32Array([
    1116352408,
    1899447441,
    3049323471,
    3921009573,
    961987163,
    1508970993,
    2453635748,
    2870763221,
    3624381080,
    310598401,
    607225278,
    1426881987,
    1925078388,
    2162078206,
    2614888103,
    3248222580,
    3835390401,
    4022224774,
    264347078,
    604807628,
    770255983,
    1249150122,
    1555081692,
    1996064986,
    2554220882,
    2821834349,
    2952996808,
    3210313671,
    3336571891,
    3584528711,
    113926993,
    338241895,
    666307205,
    773529912,
    1294757372,
    1396182291,
    1695183700,
    1986661051,
    2177026350,
    2456956037,
    2730485921,
    2820302411,
    3259730800,
    3345764771,
    3516065817,
    3600352804,
    4094571909,
    275423344,
    430227734,
    506948616,
    659060556,
    883997877,
    958139571,
    1322822218,
    1537002063,
    1747873779,
    1955562222,
    2024104815,
    2227730452,
    2361852424,
    2428436474,
    2756734187,
    3204031479,
    3329325298
  ]);
  function sha256(input) {
    const data = toBytes(input);
    const len = data.length;
    const bitLenHi = Math.floor(len / 536870912);
    const bitLenLo = len << 3 >>> 0;
    const paddedLen = len + 9 + 63 >> 6 << 6;
    const buf = new Uint8Array(paddedLen);
    buf.set(data);
    buf[len] = 128;
    const view = new DataView(buf.buffer);
    view.setUint32(paddedLen - 8, bitLenHi, false);
    view.setUint32(paddedLen - 4, bitLenLo, false);
    let h0 = 1779033703;
    let h1 = 3144134277;
    let h2 = 1013904242;
    let h3 = 2773480762;
    let h4 = 1359893119;
    let h5 = 2600822924;
    let h6 = 528734635;
    let h7 = 1541459225;
    const w = new Uint32Array(64);
    for (let offset = 0; offset < paddedLen; offset += 64) {
      for (let i = 0; i < 16; i++) {
        w[i] = view.getUint32(offset + i * 4, false);
      }
      for (let i = 16; i < 64; i++) {
        const s0 = rotr32(w[i - 15], 7) ^ rotr32(w[i - 15], 18) ^ w[i - 15] >>> 3;
        const s1 = rotr32(w[i - 2], 17) ^ rotr32(w[i - 2], 19) ^ w[i - 2] >>> 10;
        w[i] = w[i - 16] + s0 + w[i - 7] + s1 >>> 0;
      }
      let a = h0;
      let b = h1;
      let c = h2;
      let d = h3;
      let e = h4;
      let f = h5;
      let g = h6;
      let h = h7;
      for (let i = 0; i < 64; i++) {
        const S1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25);
        const ch = e & f ^ ~e & g;
        const temp1 = h + S1 + ch + SHA256_K[i] + w[i] >>> 0;
        const S0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22);
        const maj = a & b ^ a & c ^ b & c;
        const temp2 = S0 + maj >>> 0;
        h = g;
        g = f;
        f = e;
        e = d + temp1 >>> 0;
        d = c;
        c = b;
        b = a;
        a = temp1 + temp2 >>> 0;
      }
      h0 = h0 + a >>> 0;
      h1 = h1 + b >>> 0;
      h2 = h2 + c >>> 0;
      h3 = h3 + d >>> 0;
      h4 = h4 + e >>> 0;
      h5 = h5 + f >>> 0;
      h6 = h6 + g >>> 0;
      h7 = h7 + h >>> 0;
    }
    const out = new Uint8Array(32);
    const outView = new DataView(out.buffer);
    outView.setUint32(0, h0, false);
    outView.setUint32(4, h1, false);
    outView.setUint32(8, h2, false);
    outView.setUint32(12, h3, false);
    outView.setUint32(16, h4, false);
    outView.setUint32(20, h5, false);
    outView.setUint32(24, h6, false);
    outView.setUint32(28, h7, false);
    return out;
  }
  var MD5_SHIFTS = [
    7,
    12,
    17,
    22,
    7,
    12,
    17,
    22,
    7,
    12,
    17,
    22,
    7,
    12,
    17,
    22,
    5,
    9,
    14,
    20,
    5,
    9,
    14,
    20,
    5,
    9,
    14,
    20,
    5,
    9,
    14,
    20,
    4,
    11,
    16,
    23,
    4,
    11,
    16,
    23,
    4,
    11,
    16,
    23,
    4,
    11,
    16,
    23,
    6,
    10,
    15,
    21,
    6,
    10,
    15,
    21,
    6,
    10,
    15,
    21,
    6,
    10,
    15,
    21
  ];
  var MD5_K = new Uint32Array(64);
  for (let i = 0; i < 64; i++) {
    MD5_K[i] = Math.floor(Math.abs(Math.sin(i + 1)) * 4294967296) >>> 0;
  }
  function md5(input) {
    const data = toBytes(input);
    const len = data.length;
    const bitLenLo = len << 3 >>> 0;
    const bitLenHi = Math.floor(len / 536870912);
    const paddedLen = len + 9 + 63 >> 6 << 6;
    const buf = new Uint8Array(paddedLen);
    buf.set(data);
    buf[len] = 128;
    const view = new DataView(buf.buffer);
    view.setUint32(paddedLen - 8, bitLenLo, true);
    view.setUint32(paddedLen - 4, bitLenHi, true);
    let a0 = 1732584193;
    let b0 = 4023233417;
    let c0 = 2562383102;
    let d0 = 271733878;
    const m = new Uint32Array(16);
    for (let offset = 0; offset < paddedLen; offset += 64) {
      for (let i = 0; i < 16; i++) {
        m[i] = view.getUint32(offset + i * 4, true);
      }
      let a = a0;
      let b = b0;
      let c = c0;
      let d = d0;
      for (let i = 0; i < 64; i++) {
        let f;
        let g;
        if (i < 16) {
          f = b & c | ~b & d;
          g = i;
        } else if (i < 32) {
          f = d & b | ~d & c;
          g = 5 * i + 1 & 15;
        } else if (i < 48) {
          f = b ^ c ^ d;
          g = 3 * i + 5 & 15;
        } else {
          f = c ^ (b | ~d);
          g = 7 * i & 15;
        }
        const sum = a + f + MD5_K[i] + m[g] >>> 0;
        a = d;
        d = c;
        c = b;
        b = b + rotl32(sum, MD5_SHIFTS[i]) >>> 0;
      }
      a0 = a0 + a >>> 0;
      b0 = b0 + b >>> 0;
      c0 = c0 + c >>> 0;
      d0 = d0 + d >>> 0;
    }
    const out = new Uint8Array(16);
    const outView = new DataView(out.buffer);
    outView.setUint32(0, a0, true);
    outView.setUint32(4, b0, true);
    outView.setUint32(8, c0, true);
    outView.setUint32(12, d0, true);
    return out;
  }
  function md5HexUpper(input) {
    return bytesToHex(md5(input)).toUpperCase();
  }
  var SkippedRC4 = class {
    constructor(key) {
      __publicField(this, "s", new Uint8Array(256));
      __publicField(this, "i", 0);
      __publicField(this, "j", 0);
      if (key.length === 0) {
        throw new Error("RC4 key must not be empty");
      }
      for (let idx = 0; idx < 256; idx++) {
        this.s[idx] = idx;
      }
      let j = 0;
      for (let idx = 0; idx < 256; idx++) {
        j = j + this.s[idx] + key[idx % key.length] & 255;
        const tmp = this.s[idx];
        this.s[idx] = this.s[j];
        this.s[j] = tmp;
      }
      this.nextBytes(1024);
    }
    nextBytes(count) {
      for (let n = 0; n < count; n++) {
        this.i = this.i + 1 & 255;
        this.j = this.j + this.s[this.i] & 255;
        const tmp = this.s[this.i];
        this.s[this.i] = this.s[this.j];
        this.s[this.j] = tmp;
      }
    }
    process(input) {
      const out = new Uint8Array(input.length);
      for (let n = 0; n < input.length; n++) {
        this.i = this.i + 1 & 255;
        this.j = this.j + this.s[this.i] & 255;
        const tmp = this.s[this.i];
        this.s[this.i] = this.s[this.j];
        this.s[this.j] = tmp;
        const k = this.s[this.s[this.i] + this.s[this.j] & 255];
        out[n] = input[n] ^ k;
      }
      return out;
    }
  };
  function generateNonce(nowSec = Math.floor(Date.now() / 1e3)) {
    const buf = new Uint8Array(12);
    buf.set(randomBytes(8), 0);
    const minutes = Math.floor(nowSec / 60);
    new DataView(buf.buffer).setUint32(8, minutes >>> 0, false);
    return bytesToBase64(buf);
  }
  function computeSignedNonce(ssecurityBase64, nonceBase64) {
    const ssec = base64ToBytes(ssecurityBase64);
    const nonce = base64ToBytes(nonceBase64);
    return bytesToBase64(sha256(concatBytes(ssec, nonce)));
  }
  function rc4Transform(signedNonceBase64, payload) {
    const key = base64ToBytes(signedNonceBase64);
    return new SkippedRC4(key).process(payload);
  }
  function buildEncryptedRequest(path, ssecurity, plaintext, nonceOverride) {
    const nonce = nonceOverride ?? generateNonce();
    const signedNonce = computeSignedNonce(ssecurity, nonce);
    const preHashInput = `POST&${path}&data=${plaintext}&${signedNonce}`;
    const rc4HashPlain = bytesToBase64(sha1(preHashInput));
    const rc4Hash = bytesToBase64(rc4Transform(signedNonce, utf8ToBytes(rc4HashPlain)));
    const data = bytesToBase64(rc4Transform(signedNonce, utf8ToBytes(plaintext)));
    const sigInput = `POST&${path}&data=${data}&rc4_hash__=${rc4Hash}&${signedNonce}`;
    const signature = bytesToBase64(sha1(sigInput));
    return { nonce, data, rc4Hash, signature, signedNonce };
  }
  function decryptMiResponse(signedNonce, responseBase64) {
    const ciphertext = base64ToBytes(responseBase64.trim());
    return rc4Transform(signedNonce, ciphertext);
  }
  function decryptMiResponseText(signedNonce, responseBase64) {
    return bytesToUtf8(decryptMiResponse(signedNonce, responseBase64));
  }
  function computeClientSign(nonce, ssecurity) {
    return bytesToBase64(sha1(`nonce=${nonce}&${ssecurity}`));
  }
  function generateDeviceId() {
    return `wb_${bytesToHex(randomBytes(12))}`;
  }

  // ../参考项目/miband-pulse/packages/core/src/miclient/http.ts
  function splitSetCookieHeaders(raw) {
    if (!raw) return [];
    const inputs = Array.isArray(raw) ? raw : [raw];
    const out = [];
    for (const cookiesString of inputs) {
      if (!cookiesString) continue;
      let pos = 0;
      let start = 0;
      let lastComma = 0;
      let nextStart = 0;
      let cookiesSeparatorFound = false;
      const skipWhitespace = () => {
        while (pos < cookiesString.length && /\s/.test(cookiesString.charAt(pos))) {
          pos += 1;
        }
        return pos < cookiesString.length;
      };
      const notSpecialChar = () => {
        const ch = cookiesString.charAt(pos);
        return ch !== "=" && ch !== ";" && ch !== ",";
      };
      while (pos < cookiesString.length) {
        start = pos;
        cookiesSeparatorFound = false;
        while (skipWhitespace()) {
          const ch = cookiesString.charAt(pos);
          if (ch === ",") {
            lastComma = pos;
            pos += 1;
            skipWhitespace();
            nextStart = pos;
            while (pos < cookiesString.length && notSpecialChar()) {
              pos += 1;
            }
            if (pos < cookiesString.length && cookiesString.charAt(pos) === "=") {
              cookiesSeparatorFound = true;
              pos = nextStart;
              const part = cookiesString.substring(start, lastComma).trim();
              if (part) out.push(part);
              start = pos;
            } else {
              pos = lastComma + 1;
            }
          } else {
            pos += 1;
          }
        }
        if (!cookiesSeparatorFound || pos >= cookiesString.length) {
          const tail = cookiesString.substring(start).trim();
          if (tail) out.push(tail);
        }
      }
    }
    return out;
  }
  function getResponseSetCookies(res) {
    const headers = res.headers;
    if (typeof headers.getSetCookie === "function") {
      return headers.getSetCookie();
    }
    const single = res.headers.get("set-cookie");
    return splitSetCookieHeaders(single);
  }
  var fetchHttpTransport = {
    async request(req) {
      const controller = req.timeoutMs ? new AbortController() : null;
      const timeout = controller && req.timeoutMs ? setTimeout(() => controller.abort(), req.timeoutMs) : null;
      try {
        const res = await fetch(req.url, {
          method: req.method ?? "GET",
          headers: req.headers,
          body: req.body,
          redirect: req.redirect ?? "follow",
          signal: controller?.signal
        });
        const headers = {};
        res.headers.forEach((value, key) => {
          headers[key.toLowerCase()] = value;
        });
        const setCookies = getResponseSetCookies(res);
        if (req.responseType === "bytes") {
          const buf = new Uint8Array(await res.arrayBuffer());
          return {
            status: res.status,
            ok: res.ok,
            headers,
            setCookies,
            text: "",
            bytes: buf
          };
        }
        const text = await res.text();
        return {
          status: res.status,
          ok: res.ok,
          headers,
          setCookies,
          text
        };
      } finally {
        if (timeout) clearTimeout(timeout);
      }
    }
  };

  // ../参考项目/miband-pulse/packages/core/src/miclient/auth/challengeStore.ts
  var DEFAULT_MAX_PENDING_SESSIONS = 256;
  var DEFAULT_MAX_PER_OWNER = 4;
  var DEFAULT_TTL_MS = 15 * 60 * 1e3;
  var InMemoryAuthChallengeStore = class {
    constructor(options = {}) {
      __publicField(this, "sessions", /* @__PURE__ */ new Map());
      __publicField(this, "maxEntries");
      __publicField(this, "maxPerOwner");
      __publicField(this, "ttlMs");
      this.maxEntries = options.maxEntries ?? DEFAULT_MAX_PENDING_SESSIONS;
      this.maxPerOwner = options.maxPerOwner ?? DEFAULT_MAX_PER_OWNER;
      this.ttlMs = options.ttlMs ?? DEFAULT_TTL_MS;
    }
    get size() {
      return this.sessions.size;
    }
    prune(nowMs = Date.now()) {
      const cutoff = nowMs - this.ttlMs;
      for (const [id, session] of this.sessions.entries()) {
        if (session.createdAt < cutoff) {
          this.sessions.delete(id);
        }
      }
      while (this.sessions.size > this.maxEntries) {
        const oldestKey = this.sessions.keys().next().value;
        if (!oldestKey) break;
        this.sessions.delete(oldestKey);
      }
    }
    get(challengeId) {
      this.prune();
      return this.sessions.get(challengeId);
    }
    set(challengeId, session) {
      this.prune();
      if (!this.sessions.has(challengeId)) {
        if (session.ownerId && this.maxPerOwner > 0) {
          const ownerIds = [];
          for (const [id, existing] of this.sessions.entries()) {
            if (existing.ownerId === session.ownerId) ownerIds.push(id);
          }
          while (ownerIds.length >= this.maxPerOwner) {
            const evictId = ownerIds.shift();
            if (evictId) this.sessions.delete(evictId);
          }
        }
        while (this.sessions.size >= this.maxEntries) {
          const oldestKey = this.sessions.keys().next().value;
          if (!oldestKey) break;
          this.sessions.delete(oldestKey);
        }
      }
      this.sessions.set(challengeId, session);
    }
    delete(challengeId) {
      return this.sessions.delete(challengeId);
    }
    deleteByOwner(ownerId) {
      let removed = 0;
      for (const [id, session] of this.sessions.entries()) {
        if (session.ownerId === ownerId) {
          this.sessions.delete(id);
          removed += 1;
        }
      }
      return removed;
    }
    getOwner(challengeId) {
      return this.get(challengeId)?.ownerId;
    }
  };
  var defaultAuthChallengeStore = new InMemoryAuthChallengeStore();
  function cancelAuthChallenge(challengeId, store = defaultAuthChallengeStore) {
    return store.delete(challengeId);
  }

  // ../参考项目/miband-pulse/packages/core/src/miclient/auth/constants.ts
  var DEFAULT_SID = "miothealth";
  var DEFAULT_STS_CALLBACK = "https://sts-hlth.io.mi.com/healthapp/sts";
  var ACCOUNT_DOMAIN = "https://account.xiaomi.com";
  var DEFAULT_PASSPORT_UA = "APP/com.xiaomi.miwatch.pro APPV/3.49.1 iosPassportSDK/4.2.64 iOS/18.7.8 MK/aVBob25lMTQsMw== DEVT/aVBob25l DEVS/aU9T BRA/QXBwbGU= L/en_US miHSTS";
  var XIAOMI_JSON_PREFIX = "&&&START&&&";
  function stripXiaomiJsonPrefix(text) {
    const trimmed = text.trim();
    return trimmed.startsWith(XIAOMI_JSON_PREFIX) ? trimmed.slice(XIAOMI_JSON_PREFIX.length).trim() : trimmed;
  }
  function extractRawNonce(rawJsonText) {
    return rawJsonText.match(/"nonce"\s*:\s*"?(-?\d+)"?/)?.[1] ?? "";
  }
  function absAccountUrl(url) {
    return url.startsWith("http://") || url.startsWith("https://") ? url : `${ACCOUNT_DOMAIN}${url.startsWith("/") ? "" : "/"}${url}`;
  }
  function normalizeCookieDomain(domain) {
    const d = domain.trim().toLowerCase();
    return d.startsWith(".") ? d.slice(1) : d;
  }
  function isValidTokenValue(val) {
    const trimmed = (val ?? "").trim();
    return trimmed.length > 0 && trimmed.toUpperCase() !== "EXPIRED";
  }
  function parsePassportJson(res, context) {
    const raw = stripXiaomiJsonPrefix(res.text);
    try {
      const parsed = JSON.parse(raw);
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
        throw new Error("non-object JSON");
      }
      return parsed;
    } catch {
      throw new Error(
        `Xiaomi Passport returned unexpected response for ${context} (HTTP ${res.status}): ${raw.slice(0, 120)}`
      );
    }
  }

  // ../参考项目/miband-pulse/packages/core/src/miclient/auth/cookieJar.ts
  var _SimpleCookieJar = class _SimpleCookieJar {
    constructor() {
      __publicField(this, "cookies", /* @__PURE__ */ new Map());
      __publicField(this, "nextSeq", 1);
    }
    static cookieKey(domain, hostOnly, name) {
      return `${domain}|${hostOnly ? "H" : "D"}|${name}`;
    }
    set(name, value, domain = ".xiaomi.com", hostOnly = false) {
      const clean = value.replace(/^"(.*)"$/, "$1").trim();
      const normDomain = normalizeCookieDomain(domain);
      if (!clean || clean.toUpperCase() === "EXPIRED") {
        this.delete(name, normDomain, hostOnly);
        return;
      }
      this.cookies.set(_SimpleCookieJar.cookieKey(normDomain, hostOnly, name), {
        name,
        value: clean,
        domain: normDomain,
        hostOnly,
        seq: this.nextSeq++
      });
    }
    /**
     * Sets a domain cookie and removes any stale host-only or subdomain cookie of the same name
     * under that domain (e.g. an older `ick`, `step1Token`, or `identity_session` on
     * `account.xiaomi.com` that would otherwise shadow a refreshed `.xiaomi.com` value).
     */
    setOverride(name, value, domain = ".xiaomi.com") {
      const normDomain = normalizeCookieDomain(domain);
      for (const [key, entry] of this.cookies.entries()) {
        if (entry.name === name && (entry.domain === normDomain || entry.domain.endsWith(`.${normDomain}`))) {
          this.cookies.delete(key);
        }
      }
      this.set(name, value, domain, false);
    }
    delete(name, domain, hostOnly) {
      if (domain) {
        const target = normalizeCookieDomain(domain);
        if (hostOnly !== void 0) {
          this.cookies.delete(_SimpleCookieJar.cookieKey(target, hostOnly, name));
        } else {
          this.cookies.delete(_SimpleCookieJar.cookieKey(target, true, name));
          this.cookies.delete(_SimpleCookieJar.cookieKey(target, false, name));
        }
        return;
      }
      for (const [key, entry] of this.cookies.entries()) {
        if (entry.name === name) {
          this.cookies.delete(key);
        }
      }
    }
    ingestSetCookies(setCookieHeaders, requestHost) {
      const split = splitSetCookieHeaders(setCookieHeaders);
      for (const raw of split) {
        const parts = raw.split(";").map((p) => p.trim());
        if (parts.length === 0) continue;
        const eq = parts[0].indexOf("=");
        if (eq <= 0) continue;
        const name = parts[0].slice(0, eq).trim();
        const rawValue = parts[0].slice(eq + 1).trim();
        const cleanValue = rawValue.replace(/^"(.*)"$/, "$1").trim();
        const reqHost = normalizeCookieDomain(requestHost);
        let domain = reqHost;
        let hostOnly = true;
        let domainRejected = false;
        let expired = cleanValue === "" || cleanValue.toUpperCase() === "EXPIRED";
        const isTrustedXiaomiDomain = (d) => d === "xiaomi.com" || d.endsWith(".xiaomi.com") || d === "mi.com" || d.endsWith(".mi.com");
        for (const attr of parts.slice(1)) {
          const lower = attr.toLowerCase();
          if (lower.startsWith("domain=")) {
            const specified = normalizeCookieDomain(attr.slice(7));
            if (specified) {
              const directMatch = reqHost === specified || reqHost.endsWith(`.${specified}`);
              const xiaomiSiblingMatch = isTrustedXiaomiDomain(reqHost) && isTrustedXiaomiDomain(specified);
              if (directMatch || xiaomiSiblingMatch) {
                domain = specified;
                hostOnly = false;
              } else {
                domainRejected = true;
              }
            }
          } else if (lower.startsWith("max-age=")) {
            const maxAge = Number(attr.slice(8).trim());
            if (Number.isFinite(maxAge) && maxAge <= 0) expired = true;
          } else if (lower.startsWith("expires=")) {
            const expMs = Date.parse(attr.slice(8).trim());
            if (Number.isFinite(expMs) && expMs <= Date.now()) expired = true;
          }
        }
        if (domainRejected) continue;
        const isSingleValuedXiaomiAuth = _SimpleCookieJar.SINGLE_VALUED_AUTH_COOKIES.has(name) && (domain === "xiaomi.com" || domain.endsWith(".xiaomi.com"));
        if (expired) {
          if (isSingleValuedXiaomiAuth && !hostOnly) {
            for (const [key, entry] of this.cookies.entries()) {
              if (entry.name === name && (entry.domain === domain || entry.domain.endsWith(`.${domain}`))) {
                this.cookies.delete(key);
              }
            }
          } else {
            this.delete(name, domain, hostOnly);
          }
        } else {
          if (isSingleValuedXiaomiAuth) {
            for (const [key, entry] of this.cookies.entries()) {
              if (entry.name === name && (entry.domain === "xiaomi.com" || entry.domain.endsWith(".xiaomi.com"))) {
                this.cookies.delete(key);
              }
            }
          }
          this.cookies.set(_SimpleCookieJar.cookieKey(domain, hostOnly, name), {
            name,
            value: cleanValue,
            domain,
            hostOnly,
            seq: this.nextSeq++
          });
        }
      }
    }
    headerForHost(host) {
      const h = normalizeCookieDomain(host);
      const candidates = [];
      for (const entry of this.cookies.values()) {
        const matches = entry.hostOnly ? h === entry.domain : h === entry.domain || h.endsWith(`.${entry.domain}`);
        if (matches) {
          candidates.push({
            name: entry.name,
            value: entry.value,
            domainLen: entry.domain.length,
            hostOnly: entry.hostOnly,
            seq: entry.seq
          });
        }
      }
      candidates.sort(
        (a, b) => a.domainLen - b.domainLen || (a.hostOnly ? 1 : 0) - (b.hostOnly ? 1 : 0) || a.seq - b.seq
      );
      const matched = /* @__PURE__ */ new Map();
      for (const c of candidates) {
        matched.set(c.name, c.value);
      }
      return [...matched.entries()].map(([k, v]) => `${k}=${v}`).join("; ");
    }
    find(name, domainFilter) {
      let best = null;
      for (const entry of this.cookies.values()) {
        if (entry.name === name && isValidTokenValue(entry.value) && (!domainFilter || domainFilter(entry.domain))) {
          if (!best || entry.seq > best.seq) {
            best = { value: entry.value, seq: entry.seq };
          }
        }
      }
      return best?.value;
    }
    findServiceToken(sid = DEFAULT_SID) {
      return this.find(`${sid}_serviceToken`) ?? this.find("serviceToken", (d) => d === "mi.com" || d.endsWith(".mi.com"));
    }
  };
  /**
   * Single-valued Xiaomi Passport auth/identity cookies where a newly issued value
   * on `.xiaomi.com` or `account.xiaomi.com` must supersede any older value on sibling
   * Xiaomi domains rather than being shadowed by an older host-only entry.
   */
  __publicField(_SimpleCookieJar, "SINGLE_VALUED_AUTH_COOKIES", /* @__PURE__ */ new Set([
    "identity_session",
    "ick",
    "step1Token",
    "passToken",
    "userId",
    "cUserId"
  ]));
  var SimpleCookieJar = _SimpleCookieJar;
  function getHeader(res, name) {
    return res.headers[name.toLowerCase()];
  }
  function extractHeaderOrCookie(res, jar, name) {
    const hdr = getHeader(res, name)?.trim();
    if (isValidTokenValue(hdr)) return hdr;
    return jar.find(name) || "";
  }
  async function fetchWithJar(transport2, jar, url, init = {}) {
    const parsed = new URL(url);
    const headers = { ...init.headers ?? {} };
    const hasUa = Object.keys(headers).some((k) => k.toLowerCase() === "user-agent");
    if (!hasUa) {
      headers["User-Agent"] = DEFAULT_PASSPORT_UA;
    }
    const cookieHeader = jar.headerForHost(parsed.hostname);
    if (cookieHeader) {
      headers["Cookie"] = cookieHeader;
    }
    const res = await transport2.request({
      ...init,
      url,
      headers,
      redirect: "manual",
      timeoutMs: init.timeoutMs ?? 3e4
    });
    jar.ingestSetCookies(res.setCookies, parsed.hostname);
    return res;
  }

  // ../参考项目/miband-pulse/packages/core/src/miclient/types.ts
  var ALL_MI_REGIONS = [
    "cn",
    "sg",
    "us",
    "de",
    "ru",
    "i2"
  ];
  function normalizeMiRegion(code) {
    const c = (code ?? "").trim().toLowerCase();
    if (ALL_MI_REGIONS.includes(c)) {
      return c;
    }
    const countryMap = {
      cn: "cn",
      tw: "sg",
      hk: "sg",
      mo: "sg",
      sg: "sg",
      my: "sg",
      id: "sg",
      th: "sg",
      vn: "sg",
      ph: "sg",
      jp: "sg",
      kr: "sg",
      au: "sg",
      nz: "sg",
      us: "us",
      ca: "us",
      mx: "us",
      br: "us",
      de: "de",
      gb: "de",
      uk: "de",
      fr: "de",
      es: "de",
      it: "de",
      nl: "de",
      pl: "de",
      at: "de",
      be: "de",
      ch: "de",
      cz: "de",
      dk: "de",
      fi: "de",
      gr: "de",
      hu: "de",
      ie: "de",
      no: "de",
      pt: "de",
      ro: "de",
      se: "de",
      sk: "de",
      ru: "ru",
      in: "i2",
      i2: "i2"
    };
    return Object.prototype.hasOwnProperty.call(countryMap, c) ? countryMap[c] : "sg";
  }
  function miHealthHost(region) {
    const r = normalizeMiRegion(region);
    return r === "cn" ? "hlth.io.mi.com" : `${r}.hlth.io.mi.com`;
  }

  // ../参考项目/miband-pulse/packages/core/src/domain/dedupe.ts
  function mergedIntervalSec(intervals) {
    const valid = intervals.filter((iv) => iv.end > iv.start).sort((a, b) => a.start - b.start);
    if (valid.length === 0) return 0;
    let total = 0;
    let curStart = valid[0].start;
    let curEnd = valid[0].end;
    for (let i = 1; i < valid.length; i++) {
      if (valid[i].start <= curEnd) {
        curEnd = Math.max(curEnd, valid[i].end);
      } else {
        total += curEnd - curStart;
        curStart = valid[i].start;
        curEnd = valid[i].end;
      }
    }
    return total + (curEnd - curStart);
  }
  function hasSleepStages(row) {
    return row.deepMin + row.lightMin + row.remMin > 0 || row.stages.length > 0;
  }
  function sleepRecordsOverlap(a, b) {
    const overlapSec = Math.min(a.endTime, b.endTime) - Math.max(a.startTime, b.startTime);
    if (overlapSec <= 0) return false;
    const minSpan = Math.max(1, Math.min(a.endTime - a.startTime, b.endTime - b.startTime));
    return overlapSec / minSpan >= 0.5 || Math.abs(a.startTime - b.startTime) <= 300;
  }
  function donateSleepSignals(target, donor) {
    if (target.avgHrvMs == null && donor.avgHrvMs != null) target.avgHrvMs = donor.avgHrvMs;
    if (target.minHrvMs == null && donor.minHrvMs != null) target.minHrvMs = donor.minHrvMs;
    if (target.maxHrvMs == null && donor.maxHrvMs != null) target.maxHrvMs = donor.maxHrvMs;
    if (target.hrvAnalysisTimeSec == null && donor.hrvAnalysisTimeSec != null) {
      target.hrvAnalysisTimeSec = donor.hrvAnalysisTimeSec;
    }
    if (target.avgHr == null && donor.avgHr != null) target.avgHr = donor.avgHr;
    if (target.breathRate == null && donor.breathRate != null) target.breathRate = donor.breathRate;
    if (target.breathQuality == null && donor.breathQuality != null) {
      target.breathQuality = donor.breathQuality;
    }
    if (target.tzOffsetMin == null && donor.tzOffsetMin != null) {
      target.tzOffsetMin = donor.tzOffsetMin;
    }
    if ("tzIn15Min" in target && target.tzIn15Min == null && donor.tzIn15Min != null) {
      target.tzIn15Min = donor.tzIn15Min;
    }
    if (target.inBedStartTs == null && donor.inBedStartTs != null && donor.inBedStartTs <= target.startTime && Math.abs(donor.startTime - target.startTime) <= 600) {
      target.inBedStartTs = donor.inBedStartTs;
      if ("inBedStart" in target) {
        target.inBedStart = donor.inBedStartTs;
      }
    }
    if (target.inBedEndTs == null && donor.inBedEndTs != null && donor.inBedEndTs >= target.endTime && Math.abs(donor.endTime - target.endTime) <= 600) {
      target.inBedEndTs = donor.inBedEndTs;
      if ("inBedEnd" in target) {
        target.inBedEnd = donor.inBedEndTs;
      }
    }
  }
  function donateSleepStagesIfMissing(target, donor) {
    if (target.deepMin + target.lightMin + target.remMin === 0 && donor.deepMin + donor.lightMin + donor.remMin > 0) {
      target.deepMin = donor.deepMin;
      target.lightMin = donor.lightMin;
      target.remMin = donor.remMin;
      target.awakeMin = donor.awakeMin;
      if (donor.efficiency > 0) target.efficiency = donor.efficiency;
      if (donor.durationMin > target.durationMin) {
        target.durationMin = donor.durationMin;
        target.startTime = Math.min(target.startTime, donor.startTime);
        if (donor.endTime > target.endTime) {
          target.endTime = donor.endTime;
          if ("date" in target && typeof donor.date === "string") {
            target.date = donor.date;
          }
        }
      }
    }
    if (target.stages.length === 0 && donor.stages.length > 0) {
      target.stages = donor.stages;
    }
  }
  function dedupeSleepRecords(records, options) {
    if (records.length === 0) return [];
    if (records.length === 1) return [{ ...records[0] }];
    const sorted = [...records].sort((a, b) => a.startTime - b.startTime);
    const preCompare = options?.preCompare;
    const spanningIdx = /* @__PURE__ */ new Set();
    for (let i = 0; i < sorted.length; i++) {
      const s = sorted[i];
      const sSpan = Math.max(1, s.endTime - s.startTime);
      const covered = sorted.filter(
        (other, idx) => idx !== i && other.endTime - other.startTime < sSpan && Math.min(s.endTime, other.endTime) - Math.max(s.startTime, other.startTime) > 0
      );
      if (covered.length < 2) continue;
      const disjoint = [];
      for (const seg of covered) {
        const hasAnyOverlap = disjoint.some(
          (d) => Math.min(d.endTime, seg.endTime) > Math.max(d.startTime, seg.startTime)
        );
        if (!hasAnyOverlap) {
          disjoint.push(seg);
        }
      }
      if (disjoint.length < 2) continue;
      const coveredSec = mergedIntervalSec(
        disjoint.map((seg) => ({
          start: Math.max(s.startTime, seg.startTime),
          end: Math.min(s.endTime, seg.endTime)
        }))
      );
      const combinedDurationMin = disjoint.reduce((sum, seg) => sum + seg.durationMin, 0);
      const sStaged = hasSleepStages(s);
      const disjointStaged = disjoint.some((seg) => hasSleepStages(seg));
      if (coveredSec / sSpan >= 0.5 && combinedDurationMin >= s.durationMin * 0.8 && (!sStaged || disjointStaged)) {
        spanningIdx.add(i);
      }
    }
    const clusters = [];
    for (let i = 0; i < sorted.length; i++) {
      if (spanningIdx.has(i)) continue;
      const row = sorted[i];
      let matched = null;
      for (const cluster of clusters) {
        if (cluster.some((other) => sleepRecordsOverlap(row, other))) {
          matched = cluster;
          break;
        }
      }
      if (matched) matched.push(row);
      else clusters.push([row]);
    }
    const merged = clusters.map((cluster) => {
      if (cluster.length === 1) return { ...cluster[0] };
      const stagedRows = cluster.filter((r) => hasSleepStages(r));
      const refPool = stagedRows.length > 0 ? stagedRows : cluster;
      const clusterMaxDur = Math.max(1, ...refPool.map((r) => r.durationMin));
      const nearFullThreshold = clusterMaxDur * 0.85;
      const ranked = [...cluster].sort((a, b) => {
        if (preCompare) {
          const pre = preCompare(a, b);
          if (pre !== 0) return pre;
        }
        const aHasStages = hasSleepStages(a) ? 1 : 0;
        const bHasStages = hasSleepStages(b) ? 1 : 0;
        if (aHasStages !== bHasStages) return bHasStages - aHasStages;
        const aNearFull = a.durationMin >= nearFullThreshold ? 1 : 0;
        const bNearFull = b.durationMin >= nearFullThreshold ? 1 : 0;
        if (aNearFull !== bNearFull) return bNearFull - aNearFull;
        const aDetailed = a.stages.length > 0 ? 1 : 0;
        const bDetailed = b.stages.length > 0 ? 1 : 0;
        if (aDetailed !== bDetailed) return bDetailed - aDetailed;
        const aHasHrv = a.avgHrvMs != null ? 1 : 0;
        const bHasHrv = b.avgHrvMs != null ? 1 : 0;
        if (aHasHrv !== bHasHrv) return bHasHrv - aHasHrv;
        if (a.durationMin !== b.durationMin) return b.durationMin - a.durationMin;
        return a.startTime - b.startTime;
      });
      const primary = { ...ranked[0] };
      for (let i = 1; i < ranked.length; i++) {
        const donor = ranked[i];
        donateSleepSignals(primary, donor);
        donateSleepStagesIfMissing(primary, donor);
      }
      return primary;
    });
    for (const idx of spanningIdx) {
      const donor = sorted[idx];
      for (const seg of merged) {
        if (Math.min(seg.endTime, donor.endTime) - Math.max(seg.startTime, donor.startTime) > 0) {
          donateSleepSignals(seg, donor);
        }
      }
    }
    return merged.sort((a, b) => a.startTime - b.startTime);
  }
  function workoutRichnessScore(record, phone) {
    let score = phone ? 0 : 100;
    if (record.avgHr != null) score += 10;
    if (record.maxHr != null) score += 5;
    if (record.distanceM != null) score += 8;
    if (record.calories != null) score += 5;
    if (record.avgPaceSecPerKm != null) score += 5;
    if (record.steps != null) score += 3;
    if (record.elevationGainM != null || record.elevationLossM != null) score += 4;
    if (record.aerobicEffect != null || record.anaerobicEffect != null) score += 4;
    if (record.recoveryTimeHours != null) score += 2;
    if (record.avgStrideCm != null || record.avgGroundContactMs != null) score += 3;
    if (record.zonesSec.warmup + record.zonesSec.fatBurn + record.zonesSec.aerobic + record.zonesSec.anaerobic + record.zonesSec.extreme > 0) {
      score += 10;
    }
    return score;
  }
  function workoutZonesTotalSec(zones) {
    return zones.warmup + zones.fatBurn + zones.aerobic + zones.anaerobic + zones.extreme;
  }
  function donateWorkoutSignals(target, donor) {
    if (target.distanceM == null && donor.distanceM != null) {
      target.distanceM = donor.distanceM;
    }
    if (target.calories == null && donor.calories != null) {
      target.calories = donor.calories;
    }
    if (target.avgHr == null && donor.avgHr != null) {
      target.avgHr = donor.avgHr;
    }
    if (target.maxHr == null && donor.maxHr != null) {
      target.maxHr = donor.maxHr;
    }
    if (target.minHr == null && donor.minHr != null) {
      target.minHr = donor.minHr;
    }
    if (target.avgPaceSecPerKm == null && donor.avgPaceSecPerKm != null) {
      target.avgPaceSecPerKm = donor.avgPaceSecPerKm;
    }
    if (target.maxSpeedKmh == null && donor.maxSpeedKmh != null) {
      target.maxSpeedKmh = donor.maxSpeedKmh;
    }
    if (target.steps == null && donor.steps != null) {
      target.steps = donor.steps;
    }
    if (target.avgCadence == null && donor.avgCadence != null) {
      target.avgCadence = donor.avgCadence;
    }
    if (workoutZonesTotalSec(target.zonesSec) === 0 && workoutZonesTotalSec(donor.zonesSec) > 0) {
      target.zonesSec = { ...donor.zonesSec };
    }
    if (target.elevationGainM == null && donor.elevationGainM != null) {
      target.elevationGainM = donor.elevationGainM;
    }
    if (target.elevationLossM == null && donor.elevationLossM != null) {
      target.elevationLossM = donor.elevationLossM;
    }
    if (target.aerobicEffect == null && donor.aerobicEffect != null) {
      target.aerobicEffect = donor.aerobicEffect;
    }
    if (target.anaerobicEffect == null && donor.anaerobicEffect != null) {
      target.anaerobicEffect = donor.anaerobicEffect;
    }
    if (target.recoveryTimeHours == null && donor.recoveryTimeHours != null) {
      target.recoveryTimeHours = donor.recoveryTimeHours;
    }
    if (target.avgStrideCm == null && donor.avgStrideCm != null) {
      target.avgStrideCm = donor.avgStrideCm;
    }
    if (target.avgGroundContactMs == null && donor.avgGroundContactMs != null) {
      target.avgGroundContactMs = donor.avgGroundContactMs;
    }
    if (target.tzOffsetMin == null && donor.tzOffsetMin != null) {
      target.tzOffsetMin = donor.tzOffsetMin;
    }
  }
  function clusterAndMergeWorkouts(items) {
    if (items.length === 0) return [];
    const sorted = [...items].sort((a, b) => a.record.startTime - b.record.startTime);
    const clusters = [];
    for (const item of sorted) {
      const itemEnd = item.record.endTime > item.record.startTime ? item.record.endTime : item.record.startTime + Math.max(1, item.record.durationSec);
      let matched = null;
      for (const cluster of clusters) {
        const overlaps = cluster.some(({ record: other }) => {
          const otherEnd = other.endTime > other.startTime ? other.endTime : other.startTime + Math.max(1, other.durationSec);
          const overlapSec = Math.min(itemEnd, otherEnd) - Math.max(item.record.startTime, other.startTime);
          if (overlapSec <= 0) return false;
          const minSpan = Math.max(
            1,
            Math.min(itemEnd - item.record.startTime, otherEnd - other.startTime)
          );
          return overlapSec / minSpan >= 0.8;
        });
        if (overlaps) {
          matched = cluster;
          break;
        }
      }
      if (matched) matched.push(item);
      else clusters.push([item]);
    }
    return clusters.map((cluster) => {
      const ranked = [...cluster].sort(
        (a, b) => b.richness - a.richness || b.record.durationSec - a.record.durationSec
      );
      const winner = { ...ranked[0].record };
      for (let i = 1; i < ranked.length; i++) {
        donateWorkoutSignals(winner, ranked[i].record);
      }
      return winner;
    }).sort((a, b) => b.startTime - a.startTime);
  }

  // ../参考项目/miband-pulse/packages/core/src/time/index.ts
  var MAX_FORMATTER_CACHE = 64;
  var dateFormatterCache = /* @__PURE__ */ new Map();
  var minuteFormatterCache = /* @__PURE__ */ new Map();
  function getDateFormatter(timeZone) {
    let fmt = dateFormatterCache.get(timeZone);
    if (!fmt) {
      if (dateFormatterCache.size >= MAX_FORMATTER_CACHE) dateFormatterCache.clear();
      fmt = new Intl.DateTimeFormat("en-CA", {
        timeZone,
        year: "numeric",
        month: "2-digit",
        day: "2-digit"
      });
      dateFormatterCache.set(timeZone, fmt);
    }
    return fmt;
  }
  function getMinuteFormatter(timeZone) {
    let fmt = minuteFormatterCache.get(timeZone);
    if (!fmt) {
      if (minuteFormatterCache.size >= MAX_FORMATTER_CACHE) minuteFormatterCache.clear();
      fmt = new Intl.DateTimeFormat("en-US", {
        timeZone,
        minute: "numeric"
      });
      minuteFormatterCache.set(timeZone, fmt);
    }
    return fmt;
  }
  function isValidTzOffsetMin(v) {
    return typeof v === "number" && Number.isFinite(v) && v >= -720 && v <= 840;
  }
  function formatDateInTz(epochSec, timeZone) {
    return getDateFormatter(timeZone).format(new Date(epochSec * 1e3));
  }
  function formatDateWithTzOffset(epochSec, tzOffsetMin, fallbackTimeZone) {
    if (isValidTzOffsetMin(tzOffsetMin)) {
      const shifted = new Date((Math.floor(epochSec) + Math.round(tzOffsetMin) * 60) * 1e3);
      const y = shifted.getUTCFullYear();
      const m = String(shifted.getUTCMonth() + 1).padStart(2, "0");
      const d = String(shifted.getUTCDate()).padStart(2, "0");
      return `${y}-${m}-${d}`;
    }
    return formatDateInTz(epochSec, fallbackTimeZone);
  }
  function floorToLocalHourSec(epochSec, timeZone) {
    const ts = Math.floor(epochSec);
    if (!timeZone) {
      return Math.floor(ts / 3600) * 3600;
    }
    const sec = (ts % 60 + 60) % 60;
    const localMin = Number(getMinuteFormatter(timeZone).format(new Date(ts * 1e3)));
    if (!Number.isFinite(localMin)) {
      return Math.floor(ts / 3600) * 3600;
    }
    return ts - localMin * 60 - sec;
  }
  function floorToLocalHourWithOffset(epochSec, tzOffsetMin, fallbackTimeZone) {
    if (isValidTzOffsetMin(tzOffsetMin)) {
      const ts = Math.floor(epochSec);
      const localSec = ts + Math.round(tzOffsetMin) * 60;
      const rem = (localSec % 3600 + 3600) % 3600;
      return ts - rem;
    }
    return floorToLocalHourSec(epochSec, fallbackTimeZone);
  }

  // ../参考项目/miband-pulse/packages/core/src/miclient/deviceModels.ts
  var PUBLIC_WEARABLE_MODEL_RE = /^[a-z][a-z0-9_-]{1,20}\.[a-z][a-z0-9_-]{1,20}\.[a-z0-9_-]{1,32}$/;
  function sanitizeDeviceModel(raw) {
    if (typeof raw !== "string") return null;
    const cleaned = raw.trim().toLowerCase();
    if (!cleaned || cleaned.length > 48) return null;
    if (cleaned.startsWith("mihlth.xiaomi.fitness.") || cleaned.startsWith("hlth.gen_") || cleaned.endsWith(".phone") || cleaned.endsWith(".app") || cleaned.endsWith(".manually")) {
      return null;
    }
    if (!PUBLIC_WEARABLE_MODEL_RE.test(cleaned)) return null;
    return cleaned;
  }
  function parsePrimaryWearableModel(sources) {
    let best = null;
    for (const item of sources) {
      const model = sanitizeDeviceModel(item?.model);
      if (!model) continue;
      const active = Number(item?.status) === 1;
      const updatedAt = Math.max(Number(item?.update_time ?? 0) || 0, Number(item?.create_time ?? 0) || 0);
      if (!best || active && !best.active || active === best.active && updatedAt > best.updatedAt) {
        best = { model, active, updatedAt };
      }
    }
    return best?.model ?? null;
  }

  // ../参考项目/miband-pulse/packages/core/src/miclient/parsers.ts
  var HRV_MS_MIN = 5;
  var HRV_MS_MAX = 300;
  var BREATH_RATE_MIN = 6;
  var BREATH_RATE_MAX = 40;
  var SLEEP_KEYS = /* @__PURE__ */ new Set(["sleep", "watch_night_sleep", "watch_daytime_sleep"]);
  function isValidEpochSec(v) {
    return typeof v === "number" && Number.isFinite(v) && v > 0;
  }
  function numField(obj, ...keys) {
    for (const k of keys) {
      const v = obj[k];
      if (typeof v === "number" && Number.isFinite(v)) return v;
      if (typeof v === "string" && v.trim() !== "") {
        const n = Number(v);
        if (Number.isFinite(n)) return n;
      }
    }
    return null;
  }
  function isPhoneStream(sid) {
    if (!sid) return false;
    const lower = sid.trim().toLowerCase();
    return lower.startsWith("hlth.gen_") || lower.startsWith("mihlth.xiaomi.fitness.") || lower === "xiaomiwear_app" || lower === "xiaomiwear_app_manually" || lower.endsWith(".phone") || lower.endsWith(".app") || lower.endsWith(".manually");
  }
  function normalizeTzOffsetMin(input) {
    let fromSec = null;
    const rawSec = input.zoneOffsetSec;
    if (typeof rawSec === "number" && Number.isFinite(rawSec) && rawSec >= -43200 && rawSec <= 50400 && rawSec % 900 === 0) {
      fromSec = Math.round(rawSec / 60);
    }
    let from15Min = null;
    const raw15 = input.tzIn15Min;
    if (typeof raw15 === "number" && Number.isFinite(raw15) && Number.isInteger(raw15) && raw15 >= -48 && raw15 <= 56) {
      from15Min = raw15 * 15;
    }
    if (fromSec != null && from15Min != null) {
      if (fromSec === 0 && from15Min !== 0) return from15Min;
      if (from15Min === 0 && fromSec !== 0) return fromSec;
      return fromSec;
    }
    return fromSec ?? from15Min;
  }
  function extractEntryTzOffsetMin(obj, envelopeZoneOffset) {
    const fromEnvelope = normalizeTzOffsetMin({ zoneOffsetSec: envelopeZoneOffset });
    const fromPayloadSec = normalizeTzOffsetMin({
      zoneOffsetSec: numField(obj, "zone_offset", "zoneOffset")
    });
    const from15Min = normalizeTzOffsetMin({ tzIn15Min: numField(obj, "timezone", "tz") });
    const candidates = [fromEnvelope, fromPayloadSec, from15Min].filter(
      (v) => v != null
    );
    if (candidates.length === 0) return null;
    const nonZero = candidates.find((v) => v !== 0);
    return nonZero ?? candidates[0];
  }
  function parseHeartRateSamples(entries) {
    const map = /* @__PURE__ */ new Map();
    for (const entry of entries) {
      try {
        const obj = JSON.parse(entry.value);
        const bpm = numField(obj, "bpm", "hr");
        const ts = numField(obj, "time") ?? entry.time;
        if (bpm == null || bpm < 25 || bpm > 240 || !isValidEpochSec(ts)) continue;
        const tzOffsetMin = extractEntryTzOffsetMin(obj, entry.zoneOffset) ?? void 0;
        map.set(Math.floor(ts), {
          timestamp: Math.floor(ts),
          bpm: Math.round(bpm),
          source: entry.key ?? "heart_rate",
          ...tzOffsetMin != null ? { tzOffsetMin } : {}
        });
      } catch {
      }
    }
    return [...map.values()].sort((a, b) => a.timestamp - b.timestamp);
  }
  function parseRestingHeartRateSamples(entries, timeZone = "Asia/Taipei") {
    const byDate = /* @__PURE__ */ new Map();
    for (const entry of entries) {
      try {
        const obj = JSON.parse(entry.value);
        const bpm = numField(obj, "bpm", "hr");
        const ts = numField(obj, "date_time", "time") ?? entry.time;
        if (bpm == null || bpm < 30 || bpm > 130 || !isValidEpochSec(ts)) continue;
        const tzOffsetMin = extractEntryTzOffsetMin(obj, entry.zoneOffset) ?? void 0;
        const date = formatDateWithTzOffset(ts, tzOffsetMin, timeZone);
        const phone = isPhoneStream(entry.sid);
        const existing = byDate.get(date);
        const sample = {
          timestamp: Math.floor(ts),
          date,
          bpm: Math.round(bpm),
          ...tzOffsetMin != null ? { tzOffsetMin } : {}
        };
        if (!existing || existing.phone && !phone || existing.phone === phone && ts >= existing.sample.timestamp) {
          byDate.set(date, { sample, phone });
        }
      } catch {
      }
    }
    return [...byDate.values()].map((v) => v.sample).sort((a, b) => a.date.localeCompare(b.date));
  }
  function fillAwakeGaps(rawStages) {
    const sorted = [...rawStages].sort((a, b) => a.startTime - b.startTime);
    const out = [];
    for (let i = 0; i < sorted.length; i++) {
      if (i > 0) {
        const gap = sorted[i].startTime - sorted[i - 1].endTime;
        if (gap >= 60) {
          out.push({
            startTime: sorted[i - 1].endTime,
            endTime: sorted[i].startTime,
            stage: 5
          });
        }
      }
      out.push(sorted[i]);
    }
    return out;
  }
  function parseSleepSessions(entries) {
    const candidates = [];
    for (const entry of entries) {
      if (entry.key && !SLEEP_KEYS.has(entry.key)) continue;
      try {
        const obj = JSON.parse(entry.value);
        const rawItems = Array.isArray(obj.items) ? obj.items : [];
        const rawStages = [];
        for (const item of rawItems) {
          if (!item || typeof item !== "object") continue;
          const rec = item;
          const startTime2 = numField(rec, "start_time", "startTime");
          const endTime2 = numField(rec, "end_time", "endTime");
          const state = numField(rec, "state", "stage");
          if (startTime2 != null && endTime2 != null && startTime2 > 0 && endTime2 > startTime2 && state != null) {
            rawStages.push({
              startTime: Math.floor(startTime2),
              endTime: Math.floor(endTime2),
              stage: Math.round(state)
            });
          }
        }
        const stages = fillAwakeGaps(rawStages);
        const rawStart = numField(obj, "bedtime", "start_time") ?? entry.time;
        const rawEnd = numField(obj, "wake_up_time", "end_time") ?? entry.time;
        if (!isValidEpochSec(rawStart) || !isValidEpochSec(rawEnd)) continue;
        const startTime = Math.floor(rawStart);
        const endTime = Math.floor(rawEnd);
        if (endTime <= startTime) continue;
        const rawBed = numField(obj, "bed_timestamp");
        const rawOutBed = numField(obj, "out_bed_timestamp");
        const inBedStartTs = rawBed != null && rawBed > 0 && rawBed <= startTime && startTime - rawBed <= 12 * 3600 ? Math.floor(rawBed) : null;
        const inBedEndTs = rawOutBed != null && rawOutBed >= endTime && rawOutBed - endTime <= 12 * 3600 ? Math.floor(rawOutBed) : null;
        const inBedStart = inBedStartTs ?? startTime;
        const inBedEnd = inBedEndTs ?? endTime;
        const stageSumMin = (code) => stages.filter((s) => s.stage === code).reduce((a, s) => a + (s.endTime - s.startTime) / 60, 0);
        const rawDeep = numField(obj, "sleep_deep_duration");
        const rawLight = numField(obj, "sleep_light_duration");
        const rawRem = numField(obj, "sleep_rem_duration");
        const rawAwake = numField(obj, "sleep_awake_duration");
        const deepMin = Math.max(0, Math.round(rawDeep != null && rawDeep >= 0 ? rawDeep : stageSumMin(3)));
        const lightMin = Math.max(0, Math.round(rawLight != null && rawLight >= 0 ? rawLight : stageSumMin(2)));
        const remMin = Math.max(0, Math.round(rawRem != null && rawRem >= 0 ? rawRem : stageSumMin(4)));
        const awakeMin = Math.max(0, Math.round(rawAwake != null && rawAwake >= 0 ? rawAwake : stageSumMin(5)));
        const rawDuration = numField(obj, "duration");
        const validDuration = rawDuration != null && rawDuration > 0 ? Math.round(rawDuration) : 0;
        const totalAsleepMin = validDuration || deepMin + lightMin + remMin || Math.max(0, Math.round((endTime - startTime) / 60) - awakeMin);
        const inBedMin = Math.max(totalAsleepMin, Math.round((inBedEnd - inBedStart) / 60));
        const reportedEff = numField(obj, "sleep_efficiency");
        const efficiency = reportedEff != null && reportedEff >= 1 && reportedEff <= 100 ? Math.round(reportedEff) : inBedMin > 0 ? Math.min(100, Math.round(totalAsleepMin / inBedMin * 100)) : 0;
        const rawAvgHrv = numField(obj, "avg_hrv", "avgHrv");
        const avgHrvMs = rawAvgHrv != null && rawAvgHrv >= HRV_MS_MIN && rawAvgHrv <= HRV_MS_MAX ? Math.round(rawAvgHrv * 10) / 10 : null;
        const rawMinHrv = numField(obj, "min_hrv", "minHrv");
        const minHrvMs = rawMinHrv != null && rawMinHrv >= HRV_MS_MIN && rawMinHrv <= HRV_MS_MAX ? Math.round(rawMinHrv * 10) / 10 : null;
        const rawMaxHrv = numField(obj, "max_hrv", "maxHrv");
        const maxHrvMs = rawMaxHrv != null && rawMaxHrv >= HRV_MS_MIN && rawMaxHrv <= HRV_MS_MAX ? Math.round(rawMaxHrv * 10) / 10 : null;
        const hrvAnalysisTimeSec = numField(obj, "hrv_analysis_timestamp", "hrvAnalysisTimestamp");
        const rawAvgHr = numField(obj, "avg_hr", "avgHr");
        const avgHr = rawAvgHr != null && rawAvgHr >= 25 && rawAvgHr <= 220 ? Math.round(rawAvgHr) : null;
        const rawBreathRate = numField(
          obj,
          "avg_breath_rate",
          "avgBreathRate",
          "breath_rate",
          "respiratory_rate",
          "avg_respiratory_rate"
        );
        const breathRate = rawBreathRate != null && rawBreathRate >= BREATH_RATE_MIN && rawBreathRate <= BREATH_RATE_MAX ? Math.round(rawBreathRate * 10) / 10 : null;
        const rawBreathQuality = numField(
          obj,
          "breath_quality",
          "breathQuality",
          "sleep_breath_quality",
          "breathing_score",
          "breath_score"
        );
        const breathQuality = rawBreathQuality != null && rawBreathQuality >= 1 && rawBreathQuality <= 100 ? Math.round(rawBreathQuality) : null;
        const tzIn15Min = numField(obj, "timezone", "tz");
        const tzOffsetMin = extractEntryTzOffsetMin(obj, entry.zoneOffset) ?? void 0;
        candidates.push({
          session: {
            startTime,
            endTime,
            inBedStart,
            inBedEnd,
            inBedStartTs,
            inBedEndTs,
            durationMin: totalAsleepMin,
            deepMin,
            lightMin,
            remMin,
            awakeMin,
            efficiency,
            stages,
            avgHrvMs,
            minHrvMs,
            maxHrvMs,
            hrvAnalysisTimeSec: hrvAnalysisTimeSec != null && hrvAnalysisTimeSec > 0 ? Math.floor(hrvAnalysisTimeSec) : null,
            avgHr,
            breathRate,
            breathQuality,
            tzIn15Min,
            tzOffsetMin
          },
          phone: isPhoneStream(entry.sid)
        });
      } catch {
      }
    }
    if (candidates.length === 0) return [];
    const wearableSessions = dedupeSleepRecords(
      candidates.filter((c) => !c.phone).map((c) => c.session)
    );
    const survivingPhone = [];
    for (const pc of candidates.filter((c) => c.phone)) {
      const p = pc.session;
      const pSpan = Math.max(1, p.endTime - p.startTime);
      let coveredSec = 0;
      const overlappingWearables = [];
      for (const w of wearableSessions) {
        const ov = Math.min(p.endTime, w.endTime) - Math.max(p.startTime, w.startTime);
        if (ov > 0 || Math.abs(p.startTime - w.startTime) <= 300) {
          coveredSec += Math.max(0, ov);
          overlappingWearables.push(w);
        }
      }
      if (overlappingWearables.length > 0 && (coveredSec / pSpan >= 0.5 || overlappingWearables.some((w) => Math.abs(p.startTime - w.startTime) <= 300))) {
        for (const w of overlappingWearables) donateSleepSignals(w, p);
        if (overlappingWearables.length === 1) {
          donateSleepStagesIfMissing(overlappingWearables[0], p);
        }
      } else {
        survivingPhone.push(p);
      }
    }
    const phoneSessions = dedupeSleepRecords(survivingPhone);
    return [...wearableSessions, ...phoneSessions].sort((a, b) => a.startTime - b.startTime);
  }
  function parseSpO2Samples(entries) {
    const map = /* @__PURE__ */ new Map();
    for (const entry of entries) {
      try {
        const obj = JSON.parse(entry.value);
        const val = numField(obj, "spo2", "value");
        const ts = numField(obj, "time") ?? entry.time;
        if (val == null || val < 70 || val > 100 || !isValidEpochSec(ts)) continue;
        const tzOffsetMin = extractEntryTzOffsetMin(obj, entry.zoneOffset) ?? void 0;
        map.set(Math.floor(ts), {
          timestamp: Math.floor(ts),
          value: Math.round(val),
          ...tzOffsetMin != null ? { tzOffsetMin } : {}
        });
      } catch {
      }
    }
    return [...map.values()].sort((a, b) => a.timestamp - b.timestamp);
  }
  function parseStressSamples(entries) {
    const byTs = /* @__PURE__ */ new Map();
    for (const entry of entries) {
      try {
        const obj = JSON.parse(entry.value);
        const val = numField(obj, "stress", "value", "score");
        const ts = numField(obj, "time") ?? entry.time;
        if (val == null || val < 1 || val > 100 || !isValidEpochSec(ts)) continue;
        const floored = Math.floor(ts);
        const phone = isPhoneStream(entry.sid);
        const tzOffsetMin = extractEntryTzOffsetMin(obj, entry.zoneOffset) ?? void 0;
        const existing = byTs.get(floored);
        if (!existing || existing.phone && !phone || existing.phone === phone) {
          byTs.set(floored, {
            sample: {
              timestamp: floored,
              value: Math.round(val),
              source: entry.key ?? "stress",
              ...tzOffsetMin != null ? { tzOffsetMin } : {}
            },
            phone
          });
        }
      } catch {
      }
    }
    return [...byTs.values()].map((v) => v.sample).sort((a, b) => a.timestamp - b.timestamp);
  }
  function aggregateHourlyMetric(entries, fieldNames, timeZone) {
    const parsed = [];
    const wearableAllTz = [];
    const wearableNonZeroTz = [];
    for (const entry of entries) {
      try {
        const obj = JSON.parse(entry.value);
        const val = numField(obj, ...fieldNames);
        const ts = numField(obj, "time") ?? entry.time;
        if (val == null || val < 0 || !isValidEpochSec(ts)) continue;
        const t = Math.floor(ts);
        const tzOffsetMin = extractEntryTzOffsetMin(obj, entry.zoneOffset) ?? void 0;
        const phone = isPhoneStream(entry.sid);
        const sidKey = (entry.sid ?? "").trim();
        parsed.push({ t, val: Math.round(val), phone, sidKey, tzOffsetMin });
        if (!phone && tzOffsetMin != null) {
          wearableAllTz.push({ t, tz: tzOffsetMin });
          if (tzOffsetMin !== 0) {
            wearableNonZeroTz.push({ t, tz: tzOffsetMin });
          }
        }
      } catch {
      }
    }
    wearableAllTz.sort((a, b) => a.t - b.t);
    wearableNonZeroTz.sort((a, b) => a.t - b.t);
    const findNearestTz = (list, targetT, maxDeltaSec) => {
      if (list.length === 0) return void 0;
      let lo = 0;
      let hi = list.length - 1;
      while (lo < hi) {
        const mid = lo + hi >> 1;
        if (list[mid].t < targetT) lo = mid + 1;
        else hi = mid;
      }
      let bestTz;
      let bestDelta = maxDeltaSec + 1;
      for (const idx of [lo - 1, lo, lo + 1]) {
        if (idx < 0 || idx >= list.length) continue;
        const delta = Math.abs(list[idx].t - targetT);
        if (delta < bestDelta) {
          bestDelta = delta;
          bestTz = list[idx].tz;
        }
      }
      return bestDelta <= maxDeltaSec ? bestTz : void 0;
    };
    const buckets = /* @__PURE__ */ new Map();
    for (const row of parsed) {
      let effectiveTz = row.tzOffsetMin;
      if (effectiveTz === 0) {
        const nearbyNonZero = findNearestTz(wearableNonZeroTz, row.t, 3600);
        if (nearbyNonZero != null) {
          effectiveTz = nearbyNonZero;
        } else if (row.phone) {
          const nearestWearable = findNearestTz(wearableAllTz, row.t, 43200);
          if (nearestWearable != null) {
            effectiveTz = nearestWearable;
          }
        }
      }
      const hourTs = floorToLocalHourWithOffset(row.t, effectiveTz, timeZone);
      let bucket = buckets.get(hourTs);
      if (!bucket) {
        bucket = { wearableBySid: /* @__PURE__ */ new Map(), phoneBySid: /* @__PURE__ */ new Map() };
        buckets.set(hourTs, bucket);
      }
      if (effectiveTz != null) {
        if (row.phone) {
          if (bucket.phoneTzOffsetMin == null || bucket.phoneTzOffsetMin === 0 && effectiveTz !== 0) {
            bucket.phoneTzOffsetMin = effectiveTz;
          }
        } else if (bucket.wearableTzOffsetMin == null || bucket.wearableTzOffsetMin === 0 && effectiveTz !== 0) {
          bucket.wearableTzOffsetMin = effectiveTz;
        }
      }
      const targetMap = row.phone ? bucket.phoneBySid : bucket.wearableBySid;
      let stream = targetMap.get(row.sidKey);
      if (!stream) {
        stream = /* @__PURE__ */ new Map();
        targetMap.set(row.sidKey, stream);
      }
      stream.set(row.t, Math.max(stream.get(row.t) ?? 0, row.val));
    }
    const out = [];
    for (const [hourTs, bucket] of buckets.entries()) {
      let bestWearableTotal = 0;
      for (const stream of bucket.wearableBySid.values()) {
        let sum = 0;
        for (const v of stream.values()) sum += v;
        if (sum > bestWearableTotal) bestWearableTotal = sum;
      }
      let bestPhoneTotal = 0;
      for (const stream of bucket.phoneBySid.values()) {
        let sum = 0;
        for (const v of stream.values()) sum += v;
        if (sum > bestPhoneTotal) bestPhoneTotal = sum;
      }
      const total = bestWearableTotal > 0 ? bestWearableTotal : bestPhoneTotal;
      const winningTz = bestWearableTotal > 0 ? bucket.wearableTzOffsetMin ?? bucket.phoneTzOffsetMin : bucket.phoneTzOffsetMin ?? bucket.wearableTzOffsetMin;
      out.push({
        timestamp: hourTs,
        total,
        ...winningTz != null ? { tzOffsetMin: winningTz } : {}
      });
    }
    return out.sort((a, b) => a.timestamp - b.timestamp);
  }
  function parseStepsRecords(entries, timeZone) {
    return aggregateHourlyMetric(entries, ["steps", "step"], timeZone).map(
      ({ timestamp, total, tzOffsetMin }) => ({
        timestamp,
        steps: total,
        ...tzOffsetMin != null ? { tzOffsetMin } : {}
      })
    );
  }
  function parseCaloriesRecords(entries, timeZone) {
    return aggregateHourlyMetric(entries, ["calories", "calorie", "cal"], timeZone).map(
      ({ timestamp, total, tzOffsetMin }) => ({
        timestamp,
        calories: total,
        ...tzOffsetMin != null ? { tzOffsetMin } : {}
      })
    );
  }
  function parseElevationMeters(raw) {
    if (raw == null || !Number.isFinite(raw) || raw < 0 || raw > 1e4) return null;
    return Math.round(raw * 10) / 10;
  }
  function parseTrainingEffect(raw) {
    if (raw == null || !Number.isFinite(raw) || raw <= 0 || raw > 5) return null;
    const rounded = Math.round(raw * 10) / 10;
    return rounded > 0 ? rounded : null;
  }
  function parseStrideCm(raw) {
    if (raw == null || !Number.isFinite(raw)) return null;
    if (raw >= 0.3 && raw <= 2.5) return Math.round(raw * 100);
    if (raw >= 30 && raw <= 250) return Math.round(raw);
    return null;
  }
  function parseSportRecords(rawList) {
    const deduped = /* @__PURE__ */ new Map();
    for (const item of rawList) {
      try {
        const obj = typeof item.value === "string" ? JSON.parse(item.value) : item.value;
        const startRaw = numField(obj, "start_time", "time") ?? item.time;
        const endRaw = numField(obj, "end_time");
        const durRaw = numField(obj, "duration");
        if (!isValidEpochSec(startRaw)) continue;
        const startTime = Math.floor(startRaw);
        const rawDuration = durRaw != null && durRaw > 0 ? durRaw : endRaw != null && endRaw > startTime ? endRaw - startTime : 0;
        const durationSec = Number.isFinite(rawDuration) ? Math.round(rawDuration) : 0;
        if (startTime <= 0 || durationSec <= 0) continue;
        const endTime = Math.floor(endRaw != null && endRaw > startTime ? endRaw : startTime + durationSec);
        const sportKey = (item.key || item.category || "workout").trim();
        const category = (item.category || item.key || "workout").trim();
        const distanceRaw = numField(obj, "distance");
        const caloriesRaw = numField(obj, "calories");
        const avgHrRaw = numField(obj, "avg_hrm", "avg_hr");
        const maxHrRaw = numField(obj, "max_hrm", "max_hr");
        const minHrRaw = numField(obj, "min_hrm", "min_hr");
        const avgPaceRaw = numField(obj, "avg_pace");
        const maxSpeedRaw = numField(obj, "max_speed");
        const stepsRaw = numField(obj, "steps");
        const avgCadenceRaw = numField(obj, "avg_cadence");
        const sportTypeRaw = numField(obj, "sport_type");
        const elevationGainM = parseElevationMeters(
          numField(obj, "rise_height", "elevation_gain", "total_ascent", "ascent")
        );
        const elevationLossM = parseElevationMeters(
          numField(obj, "fall_height", "elevation_loss", "total_descent", "descent")
        );
        const aerobicEffect = parseTrainingEffect(
          numField(obj, "aerobic_effect", "aerobic_train_effect", "train_effect", "training_effect")
        );
        const anaerobicEffect = parseTrainingEffect(
          numField(obj, "anaerobic_effect", "anaerobic_train_effect")
        );
        const recRaw = numField(obj, "recover_time", "recovery_time");
        const recRounded = recRaw != null && Number.isFinite(recRaw) ? Math.round(recRaw) : null;
        const recoveryTimeHours = recRounded != null && recRounded >= 1 && recRounded <= 168 ? recRounded : null;
        const avgStrideCm = parseStrideCm(
          numField(obj, "avg_stride", "avg_stride_length", "stride_length")
        );
        const gctRaw = numField(obj, "avg_ground_contact_time", "ground_contact_time", "avg_gct");
        const avgGroundContactMs = gctRaw != null && gctRaw >= 100 && gctRaw <= 600 ? Math.round(gctRaw) : null;
        const tzOffsetMin = extractEntryTzOffsetMin(obj, item.zoneOffset);
        const record = {
          startTime,
          endTime,
          sportKey,
          category,
          sportType: sportTypeRaw != null ? Math.round(sportTypeRaw) : null,
          durationSec,
          distanceM: distanceRaw != null && distanceRaw > 0 ? Math.round(distanceRaw) : null,
          calories: caloriesRaw != null && caloriesRaw > 0 ? Math.round(caloriesRaw) : null,
          avgHr: avgHrRaw != null && avgHrRaw >= 25 && avgHrRaw <= 240 ? Math.round(avgHrRaw) : null,
          maxHr: maxHrRaw != null && maxHrRaw >= 25 && maxHrRaw <= 240 ? Math.round(maxHrRaw) : null,
          minHr: minHrRaw != null && minHrRaw >= 25 && minHrRaw <= 240 ? Math.round(minHrRaw) : null,
          avgPaceSecPerKm: avgPaceRaw != null && avgPaceRaw > 0 ? Math.round(avgPaceRaw) : null,
          maxSpeedKmh: maxSpeedRaw != null && maxSpeedRaw > 0 ? Math.round(maxSpeedRaw * 10) / 10 : null,
          steps: stepsRaw != null && stepsRaw > 0 ? Math.round(stepsRaw) : null,
          avgCadence: avgCadenceRaw != null && avgCadenceRaw > 0 ? Math.round(avgCadenceRaw) : null,
          zonesSec: {
            warmup: Math.max(0, Math.round(numField(obj, "hrm_warm_up_duration") ?? 0)),
            fatBurn: Math.max(0, Math.round(numField(obj, "hrm_fat_burning_duration") ?? 0)),
            aerobic: Math.max(0, Math.round(numField(obj, "hrm_aerobic_duration") ?? 0)),
            anaerobic: Math.max(0, Math.round(numField(obj, "hrm_anaerobic_duration") ?? 0)),
            extreme: Math.max(0, Math.round(numField(obj, "hrm_extreme_duration") ?? 0))
          },
          elevationGainM,
          elevationLossM,
          aerobicEffect,
          anaerobicEffect,
          recoveryTimeHours,
          avgStrideCm,
          avgGroundContactMs,
          tzOffsetMin
        };
        const key = `${startTime}:${sportKey}`;
        const richness = workoutRichnessScore(record, isPhoneStream(item.sid));
        const existing = deduped.get(key);
        if (!existing || richness > existing.richness) {
          if (existing) donateWorkoutSignals(record, existing.record);
          deduped.set(key, { record, richness });
        } else {
          donateWorkoutSignals(existing.record, record);
        }
      } catch {
      }
    }
    return clusterAndMergeWorkouts([...deduped.values()]);
  }

  // ../参考项目/miband-pulse/packages/core/src/miclient/client.ts
  var AUTH_KEY = "rwelJuWBFJxmbMKD";
  var DEFAULT_DATA_UA = "APP/com.xiaomi.miwatch.pro APPV/3.49.1 iosPassportSDK/4.2.64 iOS/18.7.8 MK/aVBob25lMTQsMw== DEVT/aVBob25l DEVS/aU9T BRA/QXBwbGU= L/en_US miHSTS";
  var MiAuthExpiredError = class extends Error {
    constructor(message) {
      super(message);
      this.name = "MiAuthExpiredError";
    }
  };
  var MAX_CONCURRENT_REQUESTS = 6;
  var TRANSIENT_HTTP_STATUSES = /* @__PURE__ */ new Set([408, 429, 500, 502, 503, 504]);
  function isRetryableNetworkError(err) {
    if (err instanceof MiAuthExpiredError) return false;
    if (!(err instanceof Error)) return false;
    return /\[timeout\]|\[network\]|timeout|timed out|abort|network|fetch|econnreset|econnrefused|ehostunreach|enetunreach|etimedout|socket|unknownhost|connectexception|eofexception|streamreset|unable to resolve host|connection (reset|lost|closed|aborted)|cannot connect|offline|empty response|http (408|429|500|502|503|504)/i.test(
      err.message
    );
  }
  function sleepMs(ms) {
    return new Promise((resolve) => setTimeout(resolve, ms));
  }
  function parseOptionalNum(val) {
    if (typeof val === "number" && Number.isFinite(val)) return val;
    if (typeof val === "string" && val.trim() !== "") {
      const n = Number(val);
      if (Number.isFinite(n)) return n;
    }
    return void 0;
  }
  function checkMiApiCode(parsed) {
    const code = typeof parsed.code === "number" ? parsed.code : Number(parsed.code ?? 0);
    if (code !== 0) {
      const msg = String(parsed.message ?? parsed.msg ?? `Mi error ${code}`);
      if (code === 401 || code === 403 || code === -1 || /auth|token|login|expired/i.test(msg)) {
        throw new MiAuthExpiredError(msg);
      }
      throw new Error(`Mi API error (${code}): ${msg}`);
    }
  }
  var MiDataClient = class {
    constructor(credentials, transport2 = fetchHttpTransport, timeoutMs = 3e4) {
      this.credentials = credentials;
      this.transport = transport2;
      this.timeoutMs = timeoutMs;
      __publicField(this, "healthHost");
      __publicField(this, "activeRequests", 0);
      __publicField(this, "requestQueue", []);
      this.healthHost = miHealthHost(credentials.region);
    }
    async runWithSlot(fn) {
      while (this.activeRequests >= MAX_CONCURRENT_REQUESTS) {
        await new Promise((resolve) => {
          this.requestQueue.push(resolve);
        });
      }
      this.activeRequests += 1;
      try {
        return await fn();
      } finally {
        this.activeRequests -= 1;
        const next = this.requestQueue.shift();
        if (next) next();
      }
    }
    buildCookieHeader() {
      const identity = this.credentials.cUserId ? `cUserId=${this.credentials.cUserId}` : `userId=${this.credentials.userId}`;
      return [
        `serviceToken=${this.credentials.serviceToken}`,
        identity,
        `PassportDeviceId=${this.credentials.deviceId}`,
        "locale=en",
        `auth_key=${AUTH_KEY}`
      ].join("; ");
    }
    async encryptedPost(path, payload, signPath = path) {
      const maxAttempts = this.timeoutMs > 5e3 ? 3 : 1;
      let lastError;
      for (let attempt = 1; attempt <= maxAttempts; attempt++) {
        try {
          return await this.runWithSlot(() => this.encryptedPostOnce(path, payload, signPath));
        } catch (err) {
          lastError = err;
          if (attempt >= maxAttempts || !isRetryableNetworkError(err)) {
            throw err;
          }
          const retryAfterMs = err?.retryAfterMs;
          const baseDelay = typeof retryAfterMs === "number" && Number.isFinite(retryAfterMs) && retryAfterMs > 0 ? Math.min(1e4, retryAfterMs) : 300 * 2 ** (attempt - 1);
          const jitter = Math.floor(Math.random() * 200);
          await sleepMs(baseDelay + jitter);
        }
      }
      throw lastError;
    }
    async encryptedPostOnce(path, payload, signPath = path) {
      const plaintext = JSON.stringify(payload);
      const encrypted = buildEncryptedRequest(signPath, this.credentials.ssecurity, plaintext);
      const form = new URLSearchParams({
        _nonce: encrypted.nonce,
        data: encrypted.data,
        rc4_hash__: encrypted.rc4Hash,
        signature: encrypted.signature
      });
      const res = await this.transport.request({
        url: `https://${this.healthHost}${path}`,
        method: "POST",
        headers: {
          "Content-Type": "application/x-www-form-urlencoded",
          "User-Agent": DEFAULT_DATA_UA,
          Cookie: this.buildCookieHeader()
        },
        body: form.toString(),
        redirect: "follow",
        responseType: "text",
        timeoutMs: this.timeoutMs
      });
      const bodyText = res.text.trim();
      if (res.status === 401 || res.status === 403) {
        throw new MiAuthExpiredError(`Mi cloud rejected session (HTTP ${res.status})`);
      }
      if (!res.ok) {
        const prefix = TRANSIENT_HTTP_STATUSES.has(res.status) ? "Transient " : "";
        const err = new Error(`${prefix}Mi cloud HTTP ${res.status}: ${bodyText.slice(0, 160)}`);
        if (res.status === 429) {
          const raRaw = res.headers["retry-after"] ?? res.headers["Retry-After"];
          const raStr = Array.isArray(raRaw) ? raRaw[0] : raRaw;
          if (raStr) {
            const secs = Number(raStr.trim());
            if (Number.isFinite(secs) && secs > 0) {
              err.retryAfterMs = Math.round(secs * 1e3);
            } else {
              const dateMs = Date.parse(raStr);
              if (Number.isFinite(dateMs) && dateMs > Date.now()) {
                err.retryAfterMs = dateMs - Date.now();
              }
            }
          }
        }
        throw err;
      }
      if (!bodyText) {
        throw new Error("Transient Mi cloud empty response (HTTP 200)");
      }
      if (bodyText.startsWith("{")) {
        try {
          const plainObj = JSON.parse(bodyText);
          if (plainObj && typeof plainObj === "object" && !Array.isArray(plainObj) && "code" in plainObj) {
            checkMiApiCode(plainObj);
            return plainObj;
          }
        } catch (err) {
          if (err instanceof MiAuthExpiredError || err instanceof Error && err.message.startsWith("Mi API error")) {
            throw err;
          }
        }
      }
      let decrypted;
      try {
        decrypted = decryptMiResponseText(encrypted.signedNonce, bodyText);
      } catch (err) {
        if (bodyText.startsWith("<") || bodyText.toLowerCase().includes("login")) {
          throw new MiAuthExpiredError("Mi cloud returned login/HTML body; session expired.");
        }
        throw new Error(`Failed to decrypt Mi response: ${err.message}`);
      }
      let parsed;
      try {
        parsed = JSON.parse(decrypted);
      } catch {
        throw new MiAuthExpiredError("Mi cloud decrypted response is not valid JSON; session expired.");
      }
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
        throw new MiAuthExpiredError("Mi cloud decrypted response is not a JSON object; session expired.");
      }
      checkMiApiCode(parsed);
      return parsed;
    }
    async fetchAllByTime(key, startSec, endSec, maxPages = 80) {
      const all = [];
      let nextKey;
      for (let page = 0; page < maxPages; page++) {
        const payload = {
          key,
          start_time: Math.floor(startSec),
          end_time: Math.floor(endSec),
          reverse: true
        };
        if (nextKey) payload.next_key = nextKey;
        const res = await this.encryptedPost("/app/v1/data/get_fitness_data_by_time", payload);
        const list = res.result?.data_list ?? [];
        for (const item of list) {
          if (item.value != null) {
            all.push({
              key: item.key ?? key,
              time: Number(item.time ?? 0),
              value: typeof item.value === "string" ? item.value : JSON.stringify(item.value),
              sid: item.sid,
              zoneOffset: parseOptionalNum(item.zone_offset)
            });
          }
        }
        if (!res.result?.has_more || !res.result?.next_key || res.result.next_key === nextKey) {
          break;
        }
        nextKey = res.result.next_key;
      }
      return all;
    }
    /**
     * Splits multi-day high-volume queries (such as `heart_rate`, `calories`, `steps`) into
     * bounded time windows fetched concurrently. Xiaomi caps each `get_fitness_data_by_time`
     * page to ~2,200 rows (~8–10s per sequential page), so parallel day chunks speed up
     * 7d–60d syncs by ~4x without changing the returned records.
     */
    async fetchAllByTimeChunked(key, startSec, endSec, options = {}) {
      const chunkSec = Math.max(3600, Math.floor(options.chunkSec ?? 86400));
      const overlapSec = Math.max(0, Math.min(Math.floor(chunkSec / 2), Math.floor(options.overlapSec ?? 0)));
      const concurrency = Math.max(1, Math.min(6, Math.floor(options.concurrency ?? 4)));
      const s = Math.floor(startSec);
      const e = Math.floor(endSec);
      if (e - s <= chunkSec) {
        return this.fetchAllByTime(key, s, e);
      }
      const chunks = [];
      for (let cursor = e; cursor > s; cursor -= chunkSec) {
        let chunkStart = Math.max(s, cursor - chunkSec - overlapSec);
        if (overlapSec >= 3600 && chunkStart > s) {
          chunkStart = Math.max(s, Math.floor(chunkStart / 3600) * 3600);
        }
        chunks.push([chunkStart, cursor]);
        if (chunkStart <= s) break;
      }
      const buckets = new Array(chunks.length);
      let nextIdx = 0;
      let firstError = null;
      await Promise.all(
        Array.from({ length: Math.min(concurrency, chunks.length) }, async () => {
          while (nextIdx < chunks.length && !firstError) {
            const i = nextIdx++;
            const [cs, ce] = chunks[i];
            try {
              buckets[i] = await this.fetchAllByTime(key, cs, ce);
            } catch (err) {
              firstError = firstError ?? err;
              throw err;
            }
          }
        })
      );
      if (firstError) throw firstError;
      return buckets.flatMap((rows) => rows ?? []);
    }
    async fetchLatest(keys, limit = 60) {
      const params = keys.map((k) => ({ key: k, limit }));
      const res = await this.encryptedPost("/app/v1/data/get_latest_fitness_data", { params });
      const out = [];
      const results = Array.isArray(res.result) ? res.result : Array.isArray(res.result?.data_list) ? res.result.data_list : [];
      for (const item of results) {
        if (Array.isArray(item.data_list)) {
          for (const sub of item.data_list) {
            if (sub.value != null) {
              const zOff = parseOptionalNum(sub.zone_offset) ?? parseOptionalNum(item.zone_offset);
              out.push({
                key: sub.key ?? item.key,
                time: Number(sub.time ?? 0),
                value: typeof sub.value === "string" ? sub.value : JSON.stringify(sub.value),
                sid: sub.sid ?? item.sid,
                zoneOffset: zOff
              });
            }
          }
        } else if (item.value != null) {
          out.push({
            key: item.key,
            time: Number(item.time ?? 0),
            value: typeof item.value === "string" ? item.value : JSON.stringify(item.value),
            sid: item.sid,
            zoneOffset: parseOptionalNum(item.zone_offset)
          });
        }
      }
      return out;
    }
    async fetchSportRecords(startSec, endSec, maxPages = 10) {
      const all = [];
      let nextKey;
      for (let page = 0; page < maxPages; page++) {
        const payload = {
          start_time: Math.floor(startSec),
          end_time: Math.floor(endSec),
          limit: 50
        };
        if (nextKey) payload.next_key = nextKey;
        const res = await this.encryptedPost("/app/v1/data/get_sport_records_by_time", payload);
        const list = res.result?.sport_records ?? [];
        for (const item of list) {
          if (item.value != null) {
            all.push({
              key: item.key ?? "workout",
              category: item.category,
              time: Number(item.time ?? 0),
              value: typeof item.value === "string" ? item.value : JSON.stringify(item.value),
              sid: item.sid,
              zoneOffset: parseOptionalNum(item.zone_offset)
            });
          }
        }
        if (!res.result?.has_more || !res.result?.next_key || res.result.next_key === nextKey) {
          break;
        }
        nextKey = res.result.next_key;
      }
      return all;
    }
    /**
     * Fetches the user's bound wearable public model slug (e.g. `miwear.watch.q66gln`)
     * from `/app/v1/source/get_source_list`. Ignores SN, MAC, DID, tokens, and aliases.
     */
    async fetchWearableModel() {
      const res = await this.encryptedPost("/app/v1/source/get_source_list", { page_size: 20 });
      return parsePrimaryWearableModel(res.result?.list ?? []);
    }
  };

  // ../参考项目/miband-pulse/packages/core/src/miclient/auth/sts.ts
  function extractRegionFromUrl(url) {
    try {
      const u = new URL(url);
      const pIdc = u.searchParams.get("p_idc");
      if (pIdc) {
        const lower = pIdc.toLowerCase();
        if (lower.includes("china")) return "cn";
        if (lower.includes("singapore")) return "sg";
        if (lower.includes("germany") || lower.includes("europe")) return "de";
        if (lower.includes("russia")) return "ru";
        if (lower.includes("india")) return "i2";
        if (/\bus\b|united\s*states|america|oregon/.test(lower)) return "us";
      }
      const pUr = u.searchParams.get("p_ur");
      if (pUr) return pUr;
      const host = u.hostname.toLowerCase();
      if (host === "hlth.io.mi.com") return "cn";
      const match = host.match(/^([a-z0-9]+)\.hlth\.io\.mi\.com$/);
      if (match && ALL_MI_REGIONS.includes(match[1])) {
        return match[1];
      }
      return null;
    } catch {
      return null;
    }
  }
  function isAllowedXiaomiHost(url) {
    try {
      const parsed = new URL(url);
      if (parsed.protocol !== "https:") return false;
      const host = parsed.hostname.toLowerCase();
      return host === "xiaomi.com" || host.endsWith(".xiaomi.com") || host === "mi.com" || host.endsWith(".mi.com");
    } catch {
      return false;
    }
  }
  async function fetchFollowingRedirects(transport2, jar, startUrl, maxHops = 6) {
    if (!isAllowedXiaomiHost(startUrl)) {
      throw new Error("Blocked unexpected Xiaomi auth URL host.");
    }
    let currentUrl = startUrl;
    let res = await fetchWithJar(transport2, jar, currentUrl, { method: "GET" });
    for (let hop = 0; hop < maxHops; hop++) {
      const location = getHeader(res, "location");
      if (res.status >= 300 && res.status < 400 && location) {
        const nextUrl = new URL(location, currentUrl).toString();
        if (!isAllowedXiaomiHost(nextUrl)) break;
        currentUrl = nextUrl;
        res = await fetchWithJar(transport2, jar, currentUrl, { method: "GET" });
        continue;
      }
      break;
    }
    return { res, finalUrl: currentUrl };
  }
  function parseExtensionPragmaSsecurity(res) {
    const raw = getHeader(res, "extension-pragma");
    if (!raw) return "";
    try {
      const parsed = JSON.parse(raw);
      return typeof parsed.ssecurity === "string" && parsed.ssecurity.trim() ? parsed.ssecurity.trim() : "";
    } catch {
      return "";
    }
  }
  async function followStsRedirects(transport2, jar, startUrl, maxHops = 12, stopOnServiceToken = true) {
    if (!isAllowedXiaomiHost(startUrl)) {
      throw new Error("Blocked unexpected STS URL host.");
    }
    let currentUrl = startUrl;
    let region = extractRegionFromUrl(startUrl) ?? "";
    let serviceToken = "";
    let ssecurity = "";
    let cUserId = "";
    let userId = "";
    let passToken = "";
    let tipsRetried = false;
    for (let hop = 0; hop < maxHops; hop++) {
      const res = await fetchWithJar(transport2, jar, currentUrl, { method: "GET" });
      const detected = extractRegionFromUrl(currentUrl);
      if (detected && !region) region = detected;
      const pragmaSsec = parseExtensionPragmaSsecurity(res);
      if (pragmaSsec) ssecurity = pragmaSsec;
      const headerServiceToken = getHeader(res, `${DEFAULT_SID}_serviceToken`) || getHeader(res, "serviceToken");
      if (headerServiceToken && isValidTokenValue(headerServiceToken)) {
        serviceToken = headerServiceToken.trim();
      }
      const jarToken = jar.findServiceToken(DEFAULT_SID);
      if (jarToken) serviceToken = jarToken;
      cUserId = extractHeaderOrCookie(res, jar, "cUserId") || cUserId;
      userId = extractHeaderOrCookie(res, jar, "userId") || userId;
      passToken = extractHeaderOrCookie(res, jar, "passToken") || passToken;
      const location = getHeader(res, "location");
      if (res.status >= 300 && res.status < 400 && location) {
        const nextUrl = new URL(location, currentUrl).toString();
        if (!isAllowedXiaomiHost(nextUrl)) {
          throw new Error(`Blocked unexpected STS redirect host: ${new URL(nextUrl).hostname}`);
        }
        const locRegion = extractRegionFromUrl(nextUrl);
        if (locRegion) region = locRegion;
        if (stopOnServiceToken && serviceToken) break;
        currentUrl = nextUrl;
        continue;
      }
      if (!stopOnServiceToken && !tipsRetried && res.status === 200 && res.text.includes("Xiaomi Account - Tips")) {
        tipsRetried = true;
        continue;
      }
      if (!stopOnServiceToken && ssecurity && !serviceToken && res.text) {
        const stsMatch = res.text.match(
          /https:\/\/[a-z0-9.-]*(?:hlth\.io\.mi\.com|sts[^\s"'<>]*)[^\s"'<>]*/i
        );
        if (stsMatch && isAllowedXiaomiHost(stsMatch[0]) && stsMatch[0] !== currentUrl) {
          currentUrl = stsMatch[0];
          continue;
        }
      }
      if (serviceToken) break;
      break;
    }
    return { serviceToken, ssecurity, region, cUserId, userId, passToken, finalUrl: currentUrl };
  }
  async function fetchMetaLoginData(transport2, jar, deviceId) {
    jar.set("deviceId", deviceId, ".xiaomi.com");
    const url = `${ACCOUNT_DOMAIN}/pass/serviceLogin?sid=${encodeURIComponent(DEFAULT_SID)}&_json=true`;
    const res = await fetchWithJar(transport2, jar, url, { method: "GET" });
    const obj = parsePassportJson(res, "serviceLogin");
    const sign = String(obj._sign ?? "");
    const qs = String(obj.qs ?? `?sid=${DEFAULT_SID}&_json=true`);
    const callback = String(obj.callback ?? DEFAULT_STS_CALLBACK);
    return { sign, qs, callback };
  }
  async function exchangeAuthObject(transport2, jar, res, obj, deviceId, oldPassToken = "", rawText = "", throwAuthExpired = false) {
    const rawObjUserId = obj.userId != null ? String(obj.userId).trim() : "";
    const userId = rawObjUserId || (extractHeaderOrCookie(res, jar, "userId")?.trim() ?? "");
    const ssecurity = String(obj.ssecurity ?? "");
    const nonce = extractRawNonce(rawText) || (obj.nonce != null ? String(obj.nonce) : "");
    const location = String(obj.location ?? "");
    const rawHeaderPass = getHeader(res, "passToken")?.trim() ?? "";
    const headerPass = isValidTokenValue(rawHeaderPass) ? rawHeaderPass : "";
    const rawBodyPass = String(obj.passToken ?? "").trim();
    const bodyPassToken = isValidTokenValue(rawBodyPass) ? rawBodyPass : "";
    const cookiePassToken = jar.find("passToken") ?? "";
    let passToken = headerPass || bodyPassToken || cookiePassToken || oldPassToken;
    const rePassTokenHeader = getHeader(res, "re-pass-token");
    if (oldPassToken && bodyPassToken && bodyPassToken !== oldPassToken && rePassTokenHeader) {
      if (rePassTokenHeader.trim().toUpperCase() !== md5HexUpper(oldPassToken)) {
        passToken = oldPassToken;
      }
    }
    if (!location || !ssecurity) {
      const msg = "Xiaomi login did not return STS location/ssecurity.";
      throw throwAuthExpired ? new MiAuthExpiredError(msg) : new Error(msg);
    }
    let stsUrl = absAccountUrl(location);
    if (nonce && !stsUrl.includes("clientSign=")) {
      const sign = encodeURIComponent(computeClientSign(nonce, ssecurity));
      const sep = stsUrl.includes("?") ? "&" : "?";
      stsUrl = `${stsUrl}${sep}clientSign=${sign}&_userIdNeedEncrypt=true`;
    }
    const stsJar = new SimpleCookieJar();
    stsJar.set("deviceId", deviceId, ".xiaomi.com");
    const sts = await followStsRedirects(transport2, stsJar, stsUrl);
    if (!sts.serviceToken) {
      const msg = "Failed to obtain serviceToken from Xiaomi STS redirect.";
      throw throwAuthExpired ? new MiAuthExpiredError(msg) : new Error(msg);
    }
    const cUserId = typeof obj.cUserId === "string" && obj.cUserId.trim() || typeof obj.encryptedUserId === "string" && obj.encryptedUserId.trim() || sts.cUserId || "";
    const resolvedUserId = userId || sts.userId.trim();
    if (!resolvedUserId) {
      const msg = "Xiaomi login did not return a valid userId.";
      throw throwAuthExpired ? new MiAuthExpiredError(msg) : new Error(msg);
    }
    return {
      userId: resolvedUserId,
      ssecurity,
      serviceToken: sts.serviceToken,
      passToken: passToken || sts.passToken,
      deviceId,
      region: normalizeMiRegion(sts.region),
      cUserId
    };
  }
  async function refreshSession(current, transport2 = fetchHttpTransport) {
    if (!current.passToken || !current.userId) {
      throw new MiAuthExpiredError("Cannot refresh Mi session without passToken and userId.");
    }
    const deviceId = current.deviceId?.trim() || generateDeviceId();
    const jar = new SimpleCookieJar();
    jar.set("deviceId", deviceId, ".xiaomi.com");
    jar.set("userId", current.userId, ".xiaomi.com");
    jar.set("passToken", current.passToken, ".xiaomi.com");
    const params = new URLSearchParams({
      sid: DEFAULT_SID,
      _json: "true",
      callback: DEFAULT_STS_CALLBACK,
      d: deviceId
    });
    const res = await fetchWithJar(
      transport2,
      jar,
      `${ACCOUNT_DOMAIN}/pass/serviceLogin?${params.toString()}`,
      { method: "GET" }
    );
    const rawText = stripXiaomiJsonPrefix(res.text);
    const obj = parsePassportJson(res, "refreshSession serviceLogin");
    const code = Number(obj.code ?? -1);
    if (code !== 0 || !obj.location || !obj.ssecurity) {
      throw new MiAuthExpiredError(
        `Mi session refresh rejected (code ${code}). Please sign in again.`
      );
    }
    const refreshed = await exchangeAuthObject(
      transport2,
      jar,
      res,
      obj,
      deviceId,
      current.passToken,
      rawText,
      true
    );
    return {
      ...refreshed,
      region: current.region || refreshed.region,
      cUserId: refreshed.cUserId || current.cUserId
    };
  }

  // ../参考项目/miband-pulse/packages/core/src/miclient/auth/otp.ts
  function flagToChannel(flag) {
    return flag === 4 ? "phone" : "email";
  }
  function channelToFlag(channel) {
    return channel === "phone" ? 4 : 8;
  }
  function flagApiSuffix(flag) {
    return flag === 4 ? "Phone" : "Email";
  }
  function looksLikePhoneIdentifier(identifier) {
    const trimmed = identifier.trim();
    return !trimmed.includes("@") && /^\+?[\d][\d\s-]{6,18}$/.test(trimmed);
  }
  function isSecuritySetupInterstitialUrl(url) {
    return /\/(?:fe\/service\/setEmail|pass2\/userinfo\/start|identity\/set\/security\/info)/i.test(
      url
    );
  }
  function parseSupportedOtpFlags(listObj, notificationUrl, loginIdentifier = "") {
    const ordered = [];
    const pushUnique = (val) => {
      const n = Number(val);
      if ((n === 4 || n === 8) && !ordered.includes(n)) {
        ordered.push(n);
      }
    };
    if (listObj) {
      pushUnique(listObj.flag);
      pushUnique(listObj.option);
      if (Array.isArray(listObj.options)) {
        for (const opt of listObj.options) {
          pushUnique(opt);
        }
      }
    }
    if (ordered.length > 0) return ordered;
    try {
      const u = new URL(notificationUrl);
      const hint = u.searchParams.get("flag") ?? u.searchParams.get("_flag");
      if (hint === "4") return [4, 8];
    } catch {
    }
    if (looksLikePhoneIdentifier(loginIdentifier)) {
      return [4, 8];
    }
    return [8, 4];
  }
  function buildVerifyPageUrl(notificationUrl, flag) {
    const suffix = flagApiSuffix(flag);
    return notificationUrl.replace("/identity/authStart", `/identity/verify${suffix}`).replace("/fe/service/identity/authStart", `/fe/service/identity/verify${suffix}`);
  }
  async function warmOtpSession(session, transport2) {
    if (!session.notificationUrl) return;
    if (session.sessionWarmed) return;
    let finalNotificationUrl = session.notificationUrl;
    try {
      const started = await fetchFollowingRedirects(transport2, session.jar, session.notificationUrl, 6);
      finalNotificationUrl = started.finalUrl || session.notificationUrl;
    } catch {
    }
    session.finalNotificationUrl = finalNotificationUrl;
    let listObj = null;
    try {
      const listUrlObj = new URL(finalNotificationUrl);
      listUrlObj.pathname = "/identity/list";
      if (!listUrlObj.searchParams.has("sid")) listUrlObj.searchParams.set("sid", DEFAULT_SID);
      if (!listUrlObj.searchParams.has("_locale")) listUrlObj.searchParams.set("_locale", "en_US");
      session.identityContext = listUrlObj.searchParams.get("context") ?? "";
      const listUrl = listUrlObj.toString();
      if (!isAllowedXiaomiHost(listUrl)) {
        throw new Error("Blocked unexpected identity/list host.");
      }
      const listRes = await fetchWithJar(transport2, session.jar, listUrl, {
        method: "GET",
        headers: { Referer: finalNotificationUrl }
      });
      try {
        listObj = parsePassportJson(listRes, "identity/list");
      } catch {
        listObj = null;
      }
    } catch {
      try {
        session.identityContext = new URL(finalNotificationUrl).searchParams.get("context") ?? "";
      } catch {
        session.identityContext = "";
      }
    }
    const flags = parseSupportedOtpFlags(listObj, finalNotificationUrl, session.email);
    session.availableFlags = flags;
    if (!session.activeFlag || !flags.includes(session.activeFlag)) {
      session.activeFlag = flags[0];
    }
    session.channelTargets = session.channelTargets ?? {};
    if (listObj !== null || Boolean(session.jar.find("identity_session"))) {
      session.sessionWarmed = true;
    }
  }
  async function probeOtpChannel(session, transport2, flag) {
    const suffix = flagApiSuffix(flag);
    const referer = session.finalNotificationUrl || session.notificationUrl || ACCOUNT_DOMAIN;
    try {
      const probeRes = await fetchWithJar(
        transport2,
        session.jar,
        `${ACCOUNT_DOMAIN}/identity/auth/verify${suffix}?_flag=${flag}&_json=true`,
        { method: "GET", headers: { Referer: referer } }
      );
      const probeObj = parsePassportJson(probeRes, `verify${suffix} probe`);
      const hasCode = probeObj.code !== void 0 && probeObj.code !== null;
      const code = hasCode ? Number(probeObj.code) : 0;
      const rawTarget = flag === 4 ? probeObj.maskedPhone ?? probeObj.phone : probeObj.maskedEmail ?? probeObj.email;
      const maskedTarget = rawTarget ? String(rawTarget) : session.channelTargets?.[flag] ?? "";
      if (maskedTarget) {
        session.channelTargets = { ...session.channelTargets ?? {}, [flag]: maskedTarget };
      }
      if (hasCode && code !== 0) {
        return {
          ok: false,
          maskedTarget,
          unavailable: true,
          code,
          desc: String(probeObj.desc ?? probeObj.description ?? `Verification channel unavailable (code ${code})`)
        };
      }
      session.verifyPageUrl = buildVerifyPageUrl(referer, flag);
      return { ok: true, maskedTarget };
    } catch {
      session.verifyPageUrl = buildVerifyPageUrl(referer, flag);
      return { ok: true, maskedTarget: session.channelTargets?.[flag] ?? "" };
    }
  }
  async function sendOtpTicketForFlag(session, transport2, flag, captchaCode, deferCaptchaFetch = false) {
    const probe = await probeOtpChannel(session, transport2, flag);
    if (!probe.ok) {
      return {
        ok: false,
        unavailable: probe.unavailable,
        flag,
        code: probe.code ?? -1,
        desc: probe.desc ?? "Verification channel unavailable."
      };
    }
    const suffix = flagApiSuffix(flag);
    const retry = String(session.otpSendCount ?? 0);
    const sendParams = new URLSearchParams({ _dc: String(Date.now()) });
    if (session.identityContext) {
      sendParams.set("sid", DEFAULT_SID);
      sendParams.set("context", session.identityContext);
      sendParams.set("mask", "0");
      sendParams.set("_locale", "en_US");
    }
    const endpoint = `${ACCOUNT_DOMAIN}/identity/auth/send${suffix}Ticket?${sendParams.toString()}`;
    const trimmedCaptcha = captchaCode?.trim() ?? "";
    if (trimmedCaptcha && session.otpCaptchaIck) {
      session.jar.setOverride("ick", session.otpCaptchaIck, ".xiaomi.com");
    }
    const ick = trimmedCaptcha ? session.jar.find("ick") ?? "" : "";
    const form = new URLSearchParams({
      _flag: String(flag),
      retry,
      icode: trimmedCaptcha,
      _json: "true"
    });
    if (ick) form.set("ick", ick);
    const referer = session.verifyPageUrl || session.finalNotificationUrl || session.notificationUrl || ACCOUNT_DOMAIN;
    const res = await fetchWithJar(transport2, session.jar, endpoint, {
      method: "POST",
      headers: {
        "Content-Type": "application/x-www-form-urlencoded",
        Referer: referer,
        "X-Requested-With": "XMLHttpRequest"
      },
      body: form.toString()
    });
    const obj = parsePassportJson(res, `send${suffix}Ticket`);
    const code = Number(obj.code ?? -1);
    if (code === 0) {
      session.otpSendCount = (session.otpSendCount ?? 0) + 1;
      session.sentFlag = flag;
      session.activeFlag = flag;
      session.captchaFlag = void 0;
      session.ticketSent = true;
      session.maskedTarget = probe.maskedTarget;
      session.otpCaptchaIck = void 0;
      return { ok: true, flag, maskedTarget: probe.maskedTarget };
    }
    if (code === 87001 && obj.captchaUrl) {
      const capUrl = absAccountUrl(String(obj.captchaUrl));
      if (!isAllowedXiaomiHost(capUrl)) {
        throw new Error("Blocked unexpected OTP captcha URL host.");
      }
      if (deferCaptchaFetch) {
        return {
          ok: false,
          needsCaptcha: true,
          flag,
          maskedTarget: probe.maskedTarget,
          captchaUrl: capUrl,
          referer,
          verifyPageUrl: session.verifyPageUrl
        };
      }
      const imgRes = await fetchWithJar(transport2, session.jar, capUrl, {
        method: "GET",
        responseType: "bytes",
        headers: { Referer: referer }
      });
      const imgBytes = imgRes.bytes ?? new Uint8Array(0);
      const captchaIck = getHeader(imgRes, "ick") ?? session.jar.find("ick");
      session.otpCaptchaIck = captchaIck;
      session.captchaFlag = flag;
      if (!session.ticketSent) {
        session.activeFlag = flag;
        session.maskedTarget = probe.maskedTarget;
      }
      return {
        ok: false,
        needsCaptcha: true,
        flag,
        maskedTarget: probe.maskedTarget,
        referer,
        verifyPageUrl: session.verifyPageUrl,
        captchaImageBase64: `data:image/jpeg;base64,${bytesToBase64(imgBytes)}`,
        captchaIck
      };
    }
    session.otpCaptchaIck = void 0;
    const desc = String(obj.desc ?? obj.description ?? `Failed to send OTP (code ${code})`);
    return { ok: false, flag, code, desc };
  }
  function formatOtpSentMessage(channel, maskedTarget) {
    if (channel === "phone") {
      return maskedTarget ? `SMS verification code sent to ${maskedTarget}. Enter the 6-digit code below.` : "SMS verification code sent to your Mi account phone. Enter the 6-digit code below.";
    }
    return maskedTarget ? `Verification code sent to ${maskedTarget}. Enter the 6-digit code below.` : "Verification code sent to your Mi account email. Enter the 6-digit code below.";
  }
  function formatOtpCaptchaMessage(channel, maskedTarget) {
    const channelName = channel === "phone" ? "SMS" : "email";
    return maskedTarget ? `Enter the captcha below to send the ${channelName} code to ${maskedTarget}.` : `Enter the captcha below to send the ${channelName} verification code.`;
  }
  async function sendEmailOtp(challengeId, transportOverride, options = {}) {
    const store = options.store ?? defaultAuthChallengeStore;
    const session = store.get(challengeId);
    if (!session || !session.notificationUrl || (session.ownerId ?? null) !== (options.ownerId ?? null)) {
      throw new Error("Verification session expired. Please sign in again.");
    }
    const transport2 = transportOverride ?? session.transport;
    await warmOtpSession(session, transport2);
    const availableFlags = session.availableFlags && session.availableFlags.length > 0 ? [...session.availableFlags] : [8, 4];
    let candidates;
    if (options.channel) {
      candidates = [channelToFlag(options.channel)];
    } else if (options.allowChannelFallback) {
      candidates = availableFlags;
    } else {
      const targetFlag = options.captchaCode && session.captchaFlag ? session.captchaFlag : session.activeFlag ?? availableFlags[0];
      candidates = [targetFlag];
    }
    let captchaFallback = null;
    let lastError = "Failed to send verification code.";
    for (let i = 0; i < candidates.length; i++) {
      const flag = candidates[i];
      const deferCaptchaFetch = Boolean(
        options.allowChannelFallback && (i < candidates.length - 1 || captchaFallback !== null)
      );
      const attempt = await sendOtpTicketForFlag(
        session,
        transport2,
        flag,
        options.captchaCode,
        deferCaptchaFetch
      );
      if (attempt.ok) {
        const remainingFlags = session.availableFlags ?? availableFlags;
        const availableChannels = remainingFlags.map(flagToChannel);
        const channel = flagToChannel(flag);
        return {
          channel,
          availableChannels,
          maskedTarget: attempt.maskedTarget,
          sent: true,
          message: formatOtpSentMessage(channel, attempt.maskedTarget)
        };
      }
      if (attempt.needsCaptcha) {
        if (!captchaFallback) {
          captchaFallback = {
            flag: attempt.flag,
            maskedTarget: attempt.maskedTarget,
            captchaUrl: attempt.captchaUrl,
            referer: attempt.referer,
            verifyPageUrl: attempt.verifyPageUrl,
            captchaImageBase64: attempt.captchaImageBase64,
            captchaIck: attempt.captchaIck
          };
        }
        if (!options.allowChannelFallback) {
          break;
        }
        continue;
      }
      lastError = attempt.desc;
      const channelUnusable = attempt.unavailable || attempt.code === 66108;
      if (channelUnusable && session.availableFlags && session.availableFlags.length > 1) {
        session.availableFlags = session.availableFlags.filter((f) => f !== flag);
      }
    }
    if (captchaFallback) {
      let captchaImageBase64 = captchaFallback.captchaImageBase64;
      let captchaIck = captchaFallback.captchaIck;
      if (captchaFallback.verifyPageUrl) {
        session.verifyPageUrl = captchaFallback.verifyPageUrl;
      }
      if (!captchaImageBase64 && captchaFallback.captchaUrl) {
        const imgRes = await fetchWithJar(transport2, session.jar, captchaFallback.captchaUrl, {
          method: "GET",
          responseType: "bytes",
          headers: { Referer: captchaFallback.referer }
        });
        const imgBytes = imgRes.bytes ?? new Uint8Array(0);
        captchaIck = getHeader(imgRes, "ick") ?? session.jar.find("ick");
        captchaImageBase64 = `data:image/jpeg;base64,${bytesToBase64(imgBytes)}`;
      }
      session.captchaFlag = captchaFallback.flag;
      if (!session.ticketSent) {
        session.activeFlag = captchaFallback.flag;
        session.maskedTarget = captchaFallback.maskedTarget;
      }
      session.otpCaptchaIck = captchaIck;
      const remainingFlags = session.availableFlags ?? availableFlags;
      const availableChannels = remainingFlags.map(flagToChannel);
      const channel = flagToChannel(captchaFallback.flag);
      return {
        channel,
        availableChannels,
        maskedTarget: captchaFallback.maskedTarget,
        sent: false,
        captchaImageBase64,
        otpSendNeedsCaptcha: true,
        message: formatOtpCaptchaMessage(channel, captchaFallback.maskedTarget)
      };
    }
    throw new Error(lastError);
  }
  async function postLoginStep2(transport2, jar, userId, code, step1Token, meta, deviceId) {
    jar.setOverride("deviceId", deviceId, ".xiaomi.com");
    jar.setOverride("step1Token", step1Token, ".xiaomi.com");
    const form = new URLSearchParams({
      user: userId,
      code,
      _sign: meta.sign,
      qs: meta.qs,
      callback: meta.callback,
      trust: "true",
      sid: DEFAULT_SID,
      _json: "true",
      _locale: "en"
    });
    const res = await fetchWithJar(transport2, jar, `${ACCOUNT_DOMAIN}/pass/loginStep2`, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: form.toString()
    });
    const rawText = stripXiaomiJsonPrefix(res.text);
    const obj = parsePassportJson(res, "loginStep2");
    return { res, obj, rawText };
  }
  function formatVerifyOtpError(code, obj) {
    const rawDesc = typeof obj.desc === "string" && obj.desc.trim() || typeof obj.description === "string" && obj.description.trim() || "";
    if (code === 70014) {
      return rawDesc ? `${rawDesc} (code 70014)` : "Incorrect or expired verification code (code 70014). Please check the code or click Resend.";
    }
    if (code === 2) {
      return rawDesc ? `${rawDesc} (code 2)` : "Verification code rejected or session expired (code 2). Please click Resend to request a new code, or cancel and sign in again.";
    }
    if (code === 87001) {
      return rawDesc ? `${rawDesc} (code 87001)` : "Additional captcha verification required (code 87001). Please click Resend.";
    }
    return rawDesc || `OTP verification failed (code ${code})`;
  }
  async function verifyEmailOtp(challengeId, otpCode, transportOverride, options = {}) {
    const store = options.store ?? defaultAuthChallengeStore;
    const session = store.get(challengeId);
    if (!session || !session.notificationUrl || (session.ownerId ?? null) !== (options.ownerId ?? null)) {
      throw new Error("Verification session expired. Please sign in again.");
    }
    const transport2 = transportOverride ?? session.transport;
    await warmOtpSession(session, transport2);
    const flag = session.sentFlag ?? (session.ticketSent ? session.activeFlag ?? session.availableFlags?.[0] ?? 8 : void 0);
    if (!session.ticketSent || !flag) {
      throw new Error(
        "No verification code has been sent for this session yet. Please click Resend (or complete the captcha to send a code) first."
      );
    }
    const suffix = flagApiSuffix(flag);
    const verifyParams = new URLSearchParams({ _dc: String(Date.now()) });
    if (session.identityContext) {
      verifyParams.set("_flag", String(flag));
      verifyParams.set("_json", "true");
      verifyParams.set("sid", DEFAULT_SID);
      verifyParams.set("context", session.identityContext);
      verifyParams.set("mask", "0");
      verifyParams.set("_locale", "en_US");
    }
    const endpoint = `${ACCOUNT_DOMAIN}/identity/auth/verify${suffix}?${verifyParams.toString()}`;
    const trimmedCode = otpCode.trim();
    const ick = session.jar.find("ick") ?? "";
    const form = new URLSearchParams({
      _flag: String(flag),
      ticket: trimmedCode,
      trust: "true",
      _json: "true"
    });
    if (ick) form.set("ick", ick);
    const referer = session.verifyPageUrl || session.finalNotificationUrl || session.notificationUrl;
    const res = await fetchWithJar(transport2, session.jar, endpoint, {
      method: "POST",
      headers: {
        "Content-Type": "application/x-www-form-urlencoded",
        Referer: referer,
        "X-Requested-With": "XMLHttpRequest"
      },
      body: form.toString()
    });
    const obj = parsePassportJson(res, `verify${suffix}`);
    const code = Number(obj.code ?? -1);
    if (code !== 0) {
      throw new Error(formatVerifyOtpError(code, obj));
    }
    let finishSts = null;
    const finishUrl = obj.location ? absAccountUrl(String(obj.location)) : session.identityContext ? `${ACCOUNT_DOMAIN}/identity/result/check?sid=${encodeURIComponent(DEFAULT_SID)}&context=${encodeURIComponent(session.identityContext)}&_locale=en_US` : "";
    if (finishUrl) {
      try {
        finishSts = await followStsRedirects(transport2, session.jar, finishUrl, 12, false);
      } catch {
      }
    }
    const inlineUserId = obj.userId ? String(obj.userId).trim() : "";
    const rawInlinePass = obj.passToken ? String(obj.passToken).trim() : "";
    const validInlinePass = isValidTokenValue(rawInlinePass) ? rawInlinePass : "";
    if (inlineUserId && validInlinePass) {
      session.jar.setOverride("userId", inlineUserId, ".xiaomi.com");
      session.jar.setOverride("passToken", validInlinePass, ".xiaomi.com");
    }
    if (finishSts?.ssecurity && finishSts.serviceToken) {
      const resolvedUserId = finishSts.userId || inlineUserId || session.jar.find("userId") || session.userId || "";
      const resolvedPassToken = finishSts.passToken || validInlinePass || session.jar.find("passToken") || "";
      const resolvedCUserId = finishSts.cUserId || session.jar.find("cUserId") || "";
      if (resolvedUserId) {
        store.delete(challengeId);
        return {
          userId: resolvedUserId,
          ssecurity: finishSts.ssecurity,
          serviceToken: finishSts.serviceToken,
          passToken: resolvedPassToken,
          deviceId: session.deviceId,
          region: normalizeMiRegion(finishSts.region),
          cUserId: resolvedCUserId
        };
      }
    }
    const step1Token = extractHeaderOrCookie(res, session.jar, "step1Token");
    const step2Meta = obj._sign && obj.qs && obj.callback ? { sign: String(obj._sign), qs: String(obj.qs), callback: String(obj.callback) } : null;
    if (step1Token && step2Meta) {
      try {
        const { res: step2Res, obj: step2Obj, rawText: step2Raw } = await postLoginStep2(
          transport2,
          session.jar,
          inlineUserId || session.userId || session.email,
          trimmedCode,
          step1Token,
          step2Meta,
          session.deviceId
        );
        if (Number(step2Obj.code ?? -1) === 0 && step2Obj.location && step2Obj.ssecurity) {
          const creds = await exchangeAuthObject(
            transport2,
            session.jar,
            step2Res,
            step2Obj,
            session.deviceId,
            "",
            step2Raw
          );
          store.delete(challengeId);
          return creds;
        }
      } catch {
      }
    }
    session.jar.setOverride("deviceId", session.deviceId, ".xiaomi.com");
    const slUrl = `${ACCOUNT_DOMAIN}/pass/serviceLogin?sid=${encodeURIComponent(DEFAULT_SID)}&_json=true&callback=${encodeURIComponent(DEFAULT_STS_CALLBACK)}&d=${encodeURIComponent(session.deviceId)}`;
    const slRes = await fetchWithJar(transport2, session.jar, slUrl, { method: "GET" });
    const slRaw = stripXiaomiJsonPrefix(slRes.text);
    const slObj = parsePassportJson(slRes, "post-OTP serviceLogin");
    if (Number(slObj.code ?? -1) === 0 && slObj.location && slObj.ssecurity) {
      const creds = await exchangeAuthObject(transport2, session.jar, slRes, slObj, session.deviceId, "", slRaw);
      store.delete(challengeId);
      return creds;
    }
    const freshMeta = {
      sign: String(slObj._sign ?? ""),
      qs: String(slObj.qs ?? `?sid=${DEFAULT_SID}&_json=true`),
      callback: String(slObj.callback ?? DEFAULT_STS_CALLBACK)
    };
    const authForm = new URLSearchParams({
      sid: DEFAULT_SID,
      hash: session.passwordHash,
      callback: freshMeta.callback,
      qs: freshMeta.qs,
      user: session.email,
      _json: "true",
      _locale: "en"
    });
    if (freshMeta.sign) authForm.set("_sign", freshMeta.sign);
    const authRes = await fetchWithJar(transport2, session.jar, `${ACCOUNT_DOMAIN}/pass/serviceLoginAuth2`, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: authForm.toString()
    });
    const authRaw = stripXiaomiJsonPrefix(authRes.text);
    const authObj = parsePassportJson(authRes, "post-OTP serviceLoginAuth2");
    const authCode = Number(authObj.code ?? -1);
    if (authCode === 0 && authObj.location && authObj.ssecurity) {
      const creds = await exchangeAuthObject(transport2, session.jar, authRes, authObj, session.deviceId, "", authRaw);
      store.delete(challengeId);
      return creds;
    }
    const passToken = session.jar.find("passToken");
    const userId = inlineUserId || session.jar.find("userId") || session.userId || "";
    if (passToken && userId) {
      const creds = await refreshSession(
        {
          userId,
          ssecurity: "",
          serviceToken: "",
          passToken,
          deviceId: session.deviceId,
          region: ""
        },
        transport2
      );
      store.delete(challengeId);
      return creds;
    }
    store.delete(challengeId);
    if (isSecuritySetupInterstitialUrl(finishUrl) || finishSts?.finalUrl && isSecuritySetupInterstitialUrl(finishSts.finalUrl)) {
      throw new Error(
        "Xiaomi requires completing account security setup (such as binding a recovery email) before signing in. Please sign in once at account.xiaomi.com, finish the prompt, and then sign in here again."
      );
    }
    throw new Error(
      `OTP verified, but final login returned code ${authCode} (${String(authObj.desc ?? authObj.description ?? "")}). Please try signing in again.`
    );
  }

  // ../参考项目/miband-pulse/packages/core/src/miclient/auth/passport.ts
  async function loginWithPassword(email, password, existingDeviceId, captcha, transport2, options = {}) {
    const store = options.store ?? defaultAuthChallengeStore;
    store.prune();
    let jar;
    let deviceId;
    let meta;
    let effectiveEmail = email.trim();
    let effectivePasswordHash = md5HexUpper(password);
    let activeTransport = transport2 ?? fetchHttpTransport;
    let effectiveOwnerId = options.ownerId;
    if (captcha) {
      const prev = store.get(captcha.challengeId);
      if (!prev || (prev.ownerId ?? null) !== (options.ownerId ?? null)) {
        throw new Error("Captcha session expired. Please try signing in again.");
      }
      jar = prev.jar;
      deviceId = prev.deviceId;
      meta = prev.meta;
      effectiveEmail = prev.email;
      effectivePasswordHash = prev.passwordHash;
      effectiveOwnerId = effectiveOwnerId ?? prev.ownerId;
      activeTransport = transport2 ?? prev.transport ?? fetchHttpTransport;
      if (prev.captchaIck) {
        jar.setOverride("ick", prev.captchaIck, ".xiaomi.com");
      }
    } else {
      jar = new SimpleCookieJar();
      deviceId = existingDeviceId?.trim() || generateDeviceId();
      meta = await fetchMetaLoginData(activeTransport, jar, deviceId);
    }
    const form = new URLSearchParams({
      sid: DEFAULT_SID,
      hash: effectivePasswordHash,
      callback: meta.callback,
      qs: meta.qs,
      user: effectiveEmail,
      _json: "true",
      _locale: "en"
    });
    if (meta.sign) form.set("_sign", meta.sign);
    if (captcha?.code) form.set("captCode", captcha.code.trim());
    const res = await fetchWithJar(activeTransport, jar, `${ACCOUNT_DOMAIN}/pass/serviceLoginAuth2`, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: form.toString()
    });
    if (captcha) {
      store.delete(captcha.challengeId);
    }
    const rawAuthText = stripXiaomiJsonPrefix(res.text);
    const obj = parsePassportJson(res, "serviceLoginAuth2");
    const code = Number(obj.code ?? -1);
    if (code === 0 && obj.location && obj.ssecurity) {
      const credentials = await exchangeAuthObject(
        activeTransport,
        jar,
        res,
        obj,
        deviceId,
        "",
        rawAuthText
      );
      return { status: "success", credentials };
    }
    if (obj.captchaUrl) {
      const capUrl = absAccountUrl(String(obj.captchaUrl));
      if (!isAllowedXiaomiHost(capUrl)) {
        throw new Error("Blocked unexpected captcha URL host.");
      }
      const imgRes = await fetchWithJar(activeTransport, jar, capUrl, {
        method: "GET",
        responseType: "bytes"
      });
      const imgBytes = imgRes.bytes ?? new Uint8Array(0);
      const captchaIck = getHeader(imgRes, "ick") ?? jar.find("ick");
      const challengeId = generateDeviceId();
      store.set(challengeId, {
        jar,
        transport: activeTransport,
        email: effectiveEmail,
        passwordHash: effectivePasswordHash,
        deviceId,
        meta,
        ownerId: effectiveOwnerId,
        captchaIck,
        createdAt: Date.now()
      });
      return {
        status: "challenge",
        challenge: {
          type: "captcha",
          challengeId,
          message: "Xiaomi requires a captcha verification.",
          captchaImageBase64: `data:image/jpeg;base64,${bytesToBase64(imgBytes)}`
        }
      };
    }
    if (obj.notificationUrl) {
      const challengeId = generateDeviceId();
      const pending = {
        jar,
        transport: activeTransport,
        email: effectiveEmail,
        passwordHash: effectivePasswordHash,
        deviceId,
        meta,
        ownerId: effectiveOwnerId,
        userId: obj.userId ? String(obj.userId) : void 0,
        notificationUrl: absAccountUrl(String(obj.notificationUrl)),
        createdAt: Date.now()
      };
      store.set(challengeId, pending);
      let channel = "email";
      let availableChannels = ["email"];
      let maskedTarget = "";
      let otpSentNote = "";
      let captchaImageBase64;
      let otpSendNeedsCaptcha = false;
      try {
        const sent = await sendEmailOtp(challengeId, activeTransport, {
          allowChannelFallback: true,
          ownerId: effectiveOwnerId,
          store
        });
        channel = sent.channel;
        availableChannels = sent.availableChannels;
        maskedTarget = sent.maskedTarget;
        captchaImageBase64 = sent.captchaImageBase64;
        otpSendNeedsCaptcha = Boolean(sent.otpSendNeedsCaptcha);
        otpSentNote = sent.message ?? (otpSendNeedsCaptcha ? formatOtpCaptchaMessage(channel, maskedTarget) : formatOtpSentMessage(channel, maskedTarget));
      } catch (err) {
        if (pending.availableFlags && pending.availableFlags.length > 0) {
          availableChannels = pending.availableFlags.map(flagToChannel);
          channel = flagToChannel(pending.activeFlag ?? pending.availableFlags[0]);
        }
        otpSentNote = `Could not auto-send verification code (${err.message}). Please click Resend or try another verification method.`;
      }
      return {
        status: "challenge",
        challenge: {
          type: "otp",
          challengeId,
          channel,
          availableChannels,
          maskedTarget,
          notificationUrl: pending.notificationUrl,
          captchaImageBase64,
          otpSendNeedsCaptcha: otpSendNeedsCaptcha || void 0,
          message: otpSentNote
        }
      };
    }
    const desc = String(obj.desc ?? obj.description ?? `Xiaomi login failed (code ${code})`);
    throw new Error(desc);
  }

  // ../参考项目/miband-pulse/packages/core/src/miclient/auth/region.ts
  var REGION_PROBE_TIMEOUT_MS = 5e3;
  var REGION_FRESH_WINDOW_SEC = 7 * 24 * 60 * 60;
  var REGION_FRESH_GRACE_MS = 1e3;
  async function probeRegionShard(credentials, region, transport2, timeoutMs) {
    try {
      const client = new MiDataClient({ ...credentials, region }, transport2, timeoutMs);
      const latest = await client.fetchLatest(["sleep", "heart_rate", "steps"], 3);
      const maxTime = latest.reduce((acc, row) => Math.max(acc, row.time || 0), 0);
      return { region, reachable: true, maxTime };
    } catch {
      return { region, reachable: false, maxTime: 0 };
    }
  }
  async function discoverRegion(credentials, transport2 = fetchHttpTransport, options = {}) {
    const loginRegion = normalizeMiRegion(credentials.region);
    const nowSec = options.nowSec ?? Math.floor(Date.now() / 1e3);
    const freshCutoff = nowSec - REGION_FRESH_WINDOW_SEC;
    const freshGraceMs = options.freshGraceMs ?? REGION_FRESH_GRACE_MS;
    const timeoutMs = options.timeoutMs ?? REGION_PROBE_TIMEOUT_MS;
    const results = await new Promise(
      (resolve) => {
        const collected = [];
        let settled = false;
        let graceTimer = null;
        const finish = () => {
          if (settled) return;
          settled = true;
          if (graceTimer) {
            clearTimeout(graceTimer);
            graceTimer = null;
          }
          resolve(collected);
        };
        for (const region of ALL_MI_REGIONS) {
          void probeRegionShard(credentials, region, transport2, timeoutMs).then((res) => {
            if (settled) return;
            collected.push(res);
            if (collected.length === ALL_MI_REGIONS.length) {
              finish();
              return;
            }
            if (res.reachable && res.maxTime >= freshCutoff && !graceTimer) {
              graceTimer = setTimeout(finish, freshGraceMs);
            }
          });
        }
      }
    );
    const withData = results.filter((r) => r.reachable && r.maxTime > 0);
    if (withData.length > 0) {
      withData.sort((a, b) => b.maxTime - a.maxTime);
      return withData[0].region;
    }
    return loginRegion;
  }

  // ../参考项目/miband-pulse/packages/core/src/sync/engine.ts
  var INCREMENTAL_OVERLAP_SEC = 6 * 3600;
  var LOW_FREQ_MIN_WINDOW_SEC = 2 * 86400;
  var CHUNK_BOUNDARY_OVERLAP_SEC = 3 * 3600;
  function startOfLocalDaySec(nowSec, timeZone) {
    const todayIso = formatDateInTz(nowSec, timeZone);
    let cursor = Math.floor(nowSec / 900) * 900;
    for (let i = 0; i < 112; i++) {
      const prev = cursor - 900;
      if (formatDateInTz(prev, timeZone) !== todayIso) {
        return cursor;
      }
      cursor = prev;
    }
    return cursor - 24 * 3600;
  }
  async function runStream(name, promise, fallback, critical) {
    try {
      const value = await promise;
      return { name, critical, value, error: null };
    } catch (err) {
      if (err instanceof MiAuthExpiredError) throw err;
      const error = err instanceof Error ? err : new Error(String(err));
      return { name, critical, value: fallback, error };
    }
  }
  async function pullMiFitnessBatch(creds, days, timeZone, transport2 = fetchHttpTransport, options = {}) {
    const client = new MiDataClient(creds, transport2);
    const nowSec = Math.floor(Date.now() / 1e3);
    const fullStartSec = nowSec - days * 86400;
    const isIncremental = typeof options.sinceSec === "number" && Number.isFinite(options.sinceSec) && options.sinceSec > 0 && options.sinceSec < nowSec;
    const effectiveHrAnchor = isIncremental && typeof options.lastHrDataSec === "number" && Number.isFinite(options.lastHrDataSec) && options.lastHrDataSec > 0 && options.lastHrDataSec < options.sinceSec ? options.lastHrDataSec : options.sinceSec;
    const hrStartSec = isIncremental ? Math.max(fullStartSec, Math.floor(effectiveHrAnchor) - INCREMENTAL_OVERLAP_SEC) : fullStartSec;
    const hrQueryStartSec = isIncremental ? hrStartSec : Math.floor((hrStartSec - CHUNK_BOUNDARY_OVERLAP_SEC) / 3600) * 3600;
    const rawHourlyStartSec = isIncremental ? Math.max(
      fullStartSec,
      Math.min(startOfLocalDaySec(nowSec, timeZone), hrStartSec)
    ) : fullStartSec;
    const alignedHourlyStartSec = floorToLocalHourSec(rawHourlyStartSec, timeZone);
    const hourlyQueryStartSec = alignedHourlyStartSec - CHUNK_BOUNDARY_OVERLAP_SEC;
    const lowFreqStartSec = isIncremental ? Math.max(fullStartSec, Math.min(hrStartSec, nowSec - LOW_FREQ_MIN_WINDOW_SEC)) : fullStartSec;
    const [
      hrMain,
      hrSingle,
      sleepMain,
      sleepWatch,
      sleepDaytime,
      restingByTime,
      restingLatest,
      spo2Raw,
      stressMain,
      stressSingle,
      stepsRaw,
      caloriesRaw,
      sportRaw,
      deviceModel
    ] = await Promise.all([
      runStream(
        "heart_rate",
        client.fetchAllByTimeChunked("heart_rate", hrQueryStartSec, nowSec, {
          chunkSec: 86400,
          overlapSec: CHUNK_BOUNDARY_OVERLAP_SEC,
          concurrency: 4
        }),
        [],
        true
      ),
      runStream(
        "single_heart_rate",
        client.fetchAllByTime("single_heart_rate", hrQueryStartSec, nowSec),
        [],
        false
      ),
      runStream("sleep", client.fetchAllByTime("sleep", lowFreqStartSec, nowSec), [], true),
      runStream(
        "watch_night_sleep",
        client.fetchAllByTime("watch_night_sleep", lowFreqStartSec, nowSec),
        [],
        true
      ),
      runStream(
        "watch_daytime_sleep",
        client.fetchAllByTime("watch_daytime_sleep", lowFreqStartSec, nowSec),
        [],
        false
      ),
      runStream(
        "resting_heart_rate",
        client.fetchAllByTime("resting_heart_rate", lowFreqStartSec, nowSec),
        [],
        false
      ),
      runStream(
        "resting_latest",
        client.fetchLatest(["resting_heart_rate"], isIncremental ? 7 : Math.max(days + 5, 60)),
        [],
        false
      ),
      runStream(
        "spo2",
        client.fetchAllByTimeChunked("spo2", hrQueryStartSec, nowSec, {
          chunkSec: 3 * 86400,
          overlapSec: CHUNK_BOUNDARY_OVERLAP_SEC,
          concurrency: 4
        }),
        [],
        false
      ),
      runStream(
        "stress",
        client.fetchAllByTimeChunked("stress", hrQueryStartSec, nowSec, {
          chunkSec: 3 * 86400,
          overlapSec: CHUNK_BOUNDARY_OVERLAP_SEC,
          concurrency: 4
        }),
        [],
        false
      ),
      runStream(
        "single_stress",
        client.fetchAllByTime("single_stress", hrQueryStartSec, nowSec),
        [],
        false
      ),
      runStream(
        "steps",
        client.fetchAllByTimeChunked("steps", hourlyQueryStartSec, nowSec, {
          chunkSec: 3 * 86400,
          overlapSec: CHUNK_BOUNDARY_OVERLAP_SEC,
          concurrency: 4
        }),
        [],
        true
      ),
      runStream(
        "calories",
        client.fetchAllByTimeChunked("calories", hourlyQueryStartSec, nowSec, {
          chunkSec: 3 * 86400,
          overlapSec: CHUNK_BOUNDARY_OVERLAP_SEC,
          concurrency: 4
        }),
        [],
        false
      ),
      runStream("sport_records", client.fetchSportRecords(lowFreqStartSec, nowSec), [], false),
      runStream(
        "device_model",
        isIncremental && options.knownDeviceModel ? Promise.resolve(options.knownDeviceModel) : client.fetchWearableModel(),
        null,
        false
      )
    ]);
    const outcomes = [
      hrMain,
      hrSingle,
      sleepMain,
      sleepWatch,
      sleepDaytime,
      restingByTime,
      restingLatest,
      spo2Raw,
      stressMain,
      stressSingle,
      stepsRaw,
      caloriesRaw,
      sportRaw,
      deviceModel
    ];
    const criticalFailures = outcomes.filter((o) => o.critical && o.error != null);
    if (criticalFailures.length > 0) {
      const names = criticalFailures.map((f) => f.name).join(", ");
      throw new Error(
        `Mi Fitness sync failed on ${names}: ${criticalFailures[0].error?.message ?? "unknown error"}`
      );
    }
    const failedStreams = outcomes.filter((o) => !o.critical && o.error != null && o.name !== "device_model").map((o) => ({ name: o.name, error: o.error?.message ?? "unknown error" }));
    return {
      heartRate: parseHeartRateSamples([...hrMain.value, ...hrSingle.value]),
      restingHr: parseRestingHeartRateSamples([...restingByTime.value, ...restingLatest.value], timeZone),
      sleep: parseSleepSessions([...sleepMain.value, ...sleepWatch.value, ...sleepDaytime.value]),
      spo2: parseSpO2Samples(spo2Raw.value),
      stress: parseStressSamples([...stressMain.value, ...stressSingle.value]),
      steps: parseStepsRecords(stepsRaw.value, timeZone).filter(
        (r) => r.timestamp >= alignedHourlyStartSec
      ),
      calories: parseCaloriesRecords(caloriesRaw.value, timeZone).filter(
        (r) => r.timestamp >= alignedHourlyStartSec
      ),
      workouts: parseSportRecords(sportRaw.value),
      deviceModel: deviceModel.value,
      ...failedStreams.length > 0 ? { failedStreams } : {}
    };
  }
  async function pullMiFitnessWithAutoRefresh(creds, days, timeZone, transport2 = fetchHttpTransport, options = {}) {
    let activeCreds = creds;
    let credentialsUpdated = false;
    let batch;
    try {
      batch = await pullMiFitnessBatch(activeCreds, days, timeZone, transport2, options);
    } catch (err) {
      if (err instanceof MiAuthExpiredError && activeCreds.passToken) {
        const refreshed = await refreshSession(activeCreds, transport2);
        const region = activeCreds.region || await discoverRegion(refreshed, transport2);
        activeCreds = { ...refreshed, region };
        credentialsUpdated = true;
        await options.onCredentialsRefreshed?.(activeCreds);
        batch = await pullMiFitnessBatch(activeCreds, days, timeZone, transport2, options);
      } else {
        throw err;
      }
    }
    const windowStartSec = Math.floor(Date.now() / 1e3) - days * 86400;
    const recentRestingCount = batch.restingHr.filter((r) => r.timestamp >= windowStartSec).length;
    const recentTotal = batch.heartRate.length + batch.sleep.length + recentRestingCount + batch.spo2.length + (batch.stress?.length ?? 0) + batch.steps.length + batch.calories.length + batch.workouts.length;
    if (recentTotal === 0 && !options.sinceSec) {
      const detected = await discoverRegion(activeCreds, transport2);
      if (normalizeMiRegion(detected) !== normalizeMiRegion(activeCreds.region)) {
        activeCreds = { ...activeCreds, region: normalizeMiRegion(detected) };
        credentialsUpdated = true;
        await options.onCredentialsRefreshed?.(activeCreds);
        batch = await pullMiFitnessBatch(activeCreds, days, timeZone, transport2, options);
      }
    }
    return { batch, credentials: activeCreds, credentialsUpdated };
  }

  // scripts/protocol-entry.ts
  function transport() {
    const swift = globalThis.__miTransport;
    if (!swift || typeof swift.request !== "function") {
      throw new Error("__miTransport was not injected by Swift");
    }
    return { request: (req) => swift.request(req) };
  }
  function sessionDiag(challengeId) {
    const s = defaultAuthChallengeStore.get(challengeId);
    if (!s) return "session=GONE(TTL 15min or evicted, re-login needed)";
    return [
      "warmed=" + String(Boolean(s.sessionWarmed)),
      "ctx=" + (s.identityContext ? "ok" : "MISSING"),
      "identitySession=" + (s.jar.find("identity_session") ? "yes" : "no"),
      "ick=" + (s.jar.find("ick") ? "yes" : "no"),
      "ticketSent=" + String(Boolean(s.ticketSent)),
      "sendCount=" + String(s.otpSendCount ?? 0),
      "flags=[" + (s.availableFlags ?? []).join(",") + "]",
      "active=" + String(s.activeFlag ?? "-"),
      "target=" + String(s.maskedTarget ?? "-")
    ].join(" ");
  }
  async function dispatch(method, args) {
    const t = transport();
    switch (method) {
      case "login": {
        const captcha = args.captcha && args.captcha.challengeId ? { challengeId: String(args.captcha.challengeId), code: String(args.captcha.code ?? "") } : void 0;
        return await loginWithPassword(
          String(args.account ?? ""),
          String(args.password ?? ""),
          args.deviceId ? String(args.deviceId) : void 0,
          captcha,
          t
        );
      }
      case "sendOtp": {
        const id = String(args.challengeId ?? "");
        try {
          return await sendEmailOtp(id, t, {
            channel: args.channel,
            captchaCode: args.captchaCode ? String(args.captchaCode) : void 0,
            allowChannelFallback: args.allowChannelFallback !== false
          });
        } catch (err) {
          throw new Error(String(err?.message ?? err) + " [otp-session: " + sessionDiag(id) + "]");
        }
      }
      case "verifyOtp": {
        const id = String(args.challengeId ?? "");
        try {
          return await verifyEmailOtp(id, String(args.code ?? ""), t);
        } catch (err) {
          throw new Error(String(err?.message ?? err) + " [otp-session: " + sessionDiag(id) + "]");
        }
      }
      case "cancelChallenge": {
        cancelAuthChallenge(String(args.challengeId ?? ""));
        return { ok: true };
      }
      case "refreshSession": {
        return await refreshSession(args.credentials, t);
      }
      case "discoverRegion": {
        return await discoverRegion(args.credentials, t);
      }
      case "pull": {
        return await pullMiFitnessWithAutoRefresh(
          args.credentials,
          Number(args.days ?? 60),
          String(args.timeZone ?? "Asia/Shanghai"),
          t,
          {
            sinceSec: typeof args.sinceSec === "number" ? args.sinceSec : void 0,
            lastHrDataSec: typeof args.lastHrDataSec === "number" ? args.lastHrDataSec : void 0,
            knownDeviceModel: args.knownDeviceModel ?? null
          }
        );
      }
      default:
        throw new Error(`Unknown __miCall method: ${method}`);
    }
  }
  globalThis.__miCall = async function(method, argsJson, callback) {
    try {
      const args = argsJson ? JSON.parse(argsJson) : {};
      const result = await dispatch(String(method), args);
      callback(null, JSON.stringify(result === void 0 ? null : result));
    } catch (err) {
      callback(String(err?.message ?? err), null);
    }
  };
})();
