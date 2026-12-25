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
