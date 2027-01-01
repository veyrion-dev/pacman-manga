/// LNReader plugin host (v1.8.0): real LNReader JS plugins run in an
/// isolated QuickJS runtime (flutter_js) with a Dart fetch bridge.
/// Foundation proven live 2027-01-01 (docs/lnreader-proof.md):
/// Arabic mknov + English wuxiaworld full chain, 35/80 health-tested
/// ar/en plugins bundled ready. A plugin error/timeout disposes its
/// runtime and can never crash the app.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_js/flutter_js.dart';
import 'package:http/http.dart' as http;

import '../core/novel_models.dart';

class LnPluginMeta {
  const LnPluginMeta({
    required this.id,
    required this.name,
    required this.site,
    required this.lang,
    required this.version,
    required this.url,
    this.iconUrl = '',
  });
  final String id;
  final String name;
  final String site;

  /// 'ar' | 'en'
  final String lang;
  final String version;
  final String url;
  final String iconUrl;

  factory LnPluginMeta.fromJson(Map<String, dynamic> j) => LnPluginMeta(
    id: '${j['id'] ?? ''}',
    name: '${j['name'] ?? ''}',
    site: '${j['site'] ?? ''}',
    lang:
        '${j['lang'] ?? ''}'.contains('ar') ||
            '${j['lang'] ?? ''}'.contains('العربية')
        ? 'ar'
        : 'en',
    version: '${j['version'] ?? ''}',
    url: '${j['url'] ?? ''}',
    iconUrl: '${j['iconUrl'] ?? ''}',
  );
}

List<LnPluginMeta> parseLnIndex(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! List) return const [];
  return [
    for (final raw in decoded)
      if (raw is Map) LnPluginMeta.fromJson(Map<String, dynamic>.from(raw)),
  ].where((p) => p.id.isNotEmpty).toList();
}

/// Pornographic-by-name exclusion, same spirit as manga sources.
bool lnPluginExcluded(String name, String id) => RegExp(
  r'porn|hentai|adult|xxx|erotic',
  caseSensitive: false,
).hasMatch('$name $id');

class LnChapterRef {
  const LnChapterRef({required this.name, required this.path});
  final String name;
  final String path;
}

/// Chapter HTML -> plain paragraphs for our reader.
List<String> lnHtmlToParagraphs(String html) {
  var text = html
      .replaceAll(RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), '')
      .replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), '')
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(
        RegExp(r'</(p|div|li|h[1-6]|blockquote)>', caseSensitive: false),
        '\n\n',
      )
      .replaceAll(RegExp(r'<[^>]+>'), '');
  text = text
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");
  return text
      .split(RegExp(r'\n\s*\n'))
      .map((p) => p.replaceAll(RegExp(r'\s+'), ' ').trim())
      .where((p) => p.isNotEmpty)
      .toList();
}

const _ua =
    'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0 Mobile Safari/537.36';

/// Node/web globals QuickJS lacks (v1.11.1 device fix): host bundle
/// cheerio/dayjs code touches Buffer/atob unguarded (`typeof
/// Buffer.from` throws when Buffer is undeclared), so every LNReader
/// source failed on device with "'Buffer' is not defined" while Node
/// tests passed. Evaluated BEFORE the host bundle. Only fills gaps:
/// native setTimeout from flutter_js is kept.
const lnPolyfillPrelude = r'''
(function() {
  var g = globalThis;
  if (typeof g.global === 'undefined') g.global = g;
  function utf8Encode(str) {
    var bytes = [];
    for (var i = 0; i < str.length; i++) {
      var c = str.codePointAt(i);
      if (c > 0xffff) i++;
      if (c < 0x80) bytes.push(c);
      else if (c < 0x800) bytes.push(0xc0 | (c >> 6), 0x80 | (c & 0x3f));
      else if (c < 0x10000) bytes.push(0xe0 | (c >> 12),
        0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
      else bytes.push(0xf0 | (c >> 18), 0x80 | ((c >> 12) & 0x3f),
        0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
    }
    return new Uint8Array(bytes);
  }
  function utf8Decode(bytes) {
    var out = '', i = 0;
    while (i < bytes.length) {
      var b = bytes[i], c, n;
      if (b < 0x80) { c = b; n = 1; }
      else if ((b & 0xe0) === 0xc0) { c = b & 0x1f; n = 2; }
      else if ((b & 0xf0) === 0xe0) { c = b & 0x0f; n = 3; }
      else if ((b & 0xf8) === 0xf0) { c = b & 0x07; n = 4; }
      else { c = 0xfffd; n = 1; }
      if (n > 1) {
        if (i + n > bytes.length) { c = 0xfffd; n = bytes.length - i; }
        else for (var j = 1; j < n; j++)
          c = (c << 6) | (bytes[i + j] & 0x3f);
      }
      out += String.fromCodePoint(c);
      i += n;
    }
    return out;
  }
  var B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  function b64Decode(str) {
    var clean = String(str).replace(/[^A-Za-z0-9+/=]/g, ''), bytes = [];
    for (var i = 0; i < clean.length; i += 4) {
      var a = B64.indexOf(clean[i]), b = B64.indexOf(clean[i + 1]);
      var c = clean[i + 2] === '=' ? -1 : B64.indexOf(clean[i + 2]);
      var d = clean[i + 3] === '=' ? -1 : B64.indexOf(clean[i + 3]);
      bytes.push((a << 2) | (b >> 4));
      if (c >= 0) bytes.push(((b & 15) << 4) | (c >> 2));
      if (d >= 0) bytes.push(((c & 3) << 6) | d);
    }
    return new Uint8Array(bytes);
  }
  function b64Encode(bytes) {
    var out = '';
    for (var i = 0; i < bytes.length; i += 3) {
      var a = bytes[i], b = i + 1 < bytes.length ? bytes[i + 1] : 0;
      var c = i + 2 < bytes.length ? bytes[i + 2] : 0;
      out += B64[a >> 2] + B64[((a & 3) << 4) | (b >> 4)] +
        (i + 1 < bytes.length ? B64[((b & 15) << 2) | (c >> 6)] : '=') +
        (i + 2 < bytes.length ? B64[c & 63] : '=');
    }
    return out;
  }
  if (typeof g.atob === 'undefined') g.atob = function(s) {
    var bytes = b64Decode(s), out = '';
    for (var i = 0; i < bytes.length; i++)
      out += String.fromCharCode(bytes[i]);
    return out;
  };
  if (typeof g.btoa === 'undefined') g.btoa = function(s) {
    var bytes = new Uint8Array(s.length);
    for (var i = 0; i < s.length; i++) bytes[i] = s.charCodeAt(i) & 0xff;
    return b64Encode(bytes);
  };
  if (typeof g.TextEncoder === 'undefined') g.TextEncoder = function() {};
  if (!g.TextEncoder.prototype.encode)
    g.TextEncoder.prototype.encode = function(s) {
      return utf8Encode(String(s));
    };
  if (typeof g.TextDecoder === 'undefined') g.TextDecoder = function() {};
  if (!g.TextDecoder.prototype.decode)
    g.TextDecoder.prototype.decode = function(bytes) {
      return utf8Decode(bytes instanceof Uint8Array
        ? bytes : new Uint8Array(bytes || []));
    };
  if (typeof g.Buffer === 'undefined') {
    var LnBuffer = class extends Uint8Array {
      toString(enc) {
        enc = String(enc || 'utf8').toLowerCase();
        if (enc === 'base64') return b64Encode(this);
        if (enc === 'hex') {
          var out = '';
          for (var i = 0; i < this.length; i++)
            out += ('0' + this[i].toString(16)).slice(-2);
          return out;
        }
        if (enc === 'binary' || enc === 'latin1') {
          var s = '';
          for (var j = 0; j < this.length; j++)
            s += String.fromCharCode(this[j]);
          return s;
        }
        return utf8Decode(this);
      }
      slice(a, b) { return LnBuffer.from(super.slice(a, b)); }
      static from(input, enc) {
        if (typeof input === 'string') {
          enc = String(enc || 'utf8').toLowerCase();
          if (enc === 'base64') return new LnBuffer(b64Decode(input));
          if (enc === 'hex') {
            var bytes = [];
            for (var i = 0; i + 1 < input.length; i += 2)
              bytes.push(parseInt(input.substr(i, 2), 16));
            return new LnBuffer(bytes);
          }
          if (enc === 'binary' || enc === 'latin1') {
            var raw = new Uint8Array(input.length);
            for (var k = 0; k < input.length; k++)
              raw[k] = input.charCodeAt(k) & 0xff;
            return new LnBuffer(raw);
          }
          return new LnBuffer(utf8Encode(input));
        }
        if (input instanceof ArrayBuffer) return new LnBuffer(new Uint8Array(input));
        return new LnBuffer(input || []);
      }
      static alloc(size, fill) {
        var buf = new LnBuffer(size || 0);
        if (fill) buf.fill(typeof fill === 'number' ? fill : 0);
        return buf;
      }
      static concat(list, total) {
        var len = total || list.reduce(function(n, b) {
          return n + b.length;
        }, 0);
        var out = new LnBuffer(len), off = 0;
        list.forEach(function(b) { out.set(b, off); off += b.length; });
        return out;
      }
      static isBuffer(x) { return x instanceof LnBuffer; }
      static byteLength(s, enc) { return LnBuffer.from(s, enc).length; }
    };
    g.Buffer = LnBuffer;
  }
  if (typeof g.process === 'undefined') g.process = {
    env: {}, platform: 'android', version: 'v18.0.0',
    versions: { node: '18.0.0' },
    nextTick: function(fn) { Promise.resolve().then(fn); }
  };
  if (typeof g.setTimeout === 'undefined') {
    var timers = {}, seq = 0;
    g.setTimeout = function(fn, ms) {
      var id = ++seq;
      timers[id] = fn;
      Promise.resolve().then(function() {
        if (timers[id]) { delete timers[id]; fn(); }
      });
      return id;
    };
    g.clearTimeout = function(id) { delete timers[id]; };
  } else if (typeof g.clearTimeout === 'undefined') {
    g.clearTimeout = function(id) {
      if (g.__NATIVE_FLUTTER_JS__setTimeoutCallbacks)
        delete g.__NATIVE_FLUTTER_JS__setTimeoutCallbacks[String(id)];
    };
  }
  if (typeof g.setInterval === 'undefined')
    g.setInterval = function() { return 0; };
  if (typeof g.clearInterval === 'undefined')
    g.clearInterval = function() {};
  if (typeof g.URL === 'undefined') {
    g.URL = class {
      constructor(url, base) {
        var href = String(url);
        if (base && !/^[a-z][a-z0-9+.-]*:/i.test(href)) {
          var b = new g.URL(base);
          href = href.startsWith('//') ? b.protocol + href
            : href.startsWith('/') ? b.origin + href
            : b.origin + b.pathname.replace(/[^/]*$/, '') + href;
        }
        var m = href.match(/^([a-z][a-z0-9+.-]*:)?\/\/([^/?#]*)(\/[^?#]*)?(\?[^#]*)?(#.*)?$/i);
        if (!m) throw new TypeError('Invalid URL: ' + href);
        this.protocol = m[1] || 'https:';
        this.host = m[2] || '';
        this.hostname = this.host.split(':')[0];
        this.port = this.host.split(':')[1] || '';
        this.pathname = m[3] || '/';
        this.search = m[4] || '';
        this.hash = m[5] || '';
        this.origin = this.protocol + '//' + this.host;
        this.href = this.origin + this.pathname + this.search + this.hash;
        var params = {};
        this.search.replace(/^\?/, '').split('&').forEach(function(p) {
          if (!p) return;
          var kv = p.split('=');
          params[decodeURIComponent(kv[0])] =
            decodeURIComponent(kv[1] || '');
        });
        this.searchParams = {
          get: function(k) {
            return Object.prototype.hasOwnProperty.call(params, k)
              ? params[k] : null;
          },
          has: function(k) {
            return Object.prototype.hasOwnProperty.call(params, k);
          }
        };
      }
      toString() { return this.href; }
    };
  }
  if (typeof g.crypto === 'undefined') g.crypto = {
    getRandomValues: function(arr) {
      for (var i = 0; i < arr.length; i++)
        arr[i] = Math.floor(Math.random() * 256);
      return arr;
    },
    randomUUID: function() {
      return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g,
        function(c) {
          var r = Math.floor(Math.random() * 16);
          return (c === 'x' ? r : (r & 3) | 8).toString(16);
        });
    }
  };
})();
''';

/// JS prelude: require() shim over bundled host libs + fetch bridge.
/// Fetch requests go to Dart via sendMessage('lnfetch', json) and
/// resolve through __lnResolve(id, json).
const lnPrelude = r'''
globalThis.__lnPending = {};
globalThis.__lnSeq = 0;
globalThis.__lnResolve = function(id, payload) {
  var p = globalThis.__lnPending[id];
  if (!p) return;
  delete globalThis.__lnPending[id];
  try {
    var data = JSON.parse(payload);
    if (data.error) { p.reject(new Error(data.error)); return; }
    var headers = data.headers || {};
    p.resolve({
      status: data.status, ok: data.status >= 200 && data.status < 300,
      url: data.url || '',
      headers: { get: function(k){ return headers[String(k).toLowerCase()] || null; } },
      text: function(){ return Promise.resolve(data.body || ''); },
      json: function(){ return Promise.resolve(JSON.parse(data.body || 'null')); },
      arrayBuffer: function(){ return Promise.resolve(new ArrayBuffer(0)); }
    });
  } catch (e) { p.reject(e); }
};
function __lnFetch(url, init) {
  init = init || {};
  return new Promise(function(resolve, reject) {
    var id = ++globalThis.__lnSeq;
    globalThis.__lnPending[id] = { resolve: resolve, reject: reject };
    sendMessage('lnfetch', JSON.stringify({
      id: id, url: String(url), method: init.method || 'GET',
      headers: init.headers || {}, body: init.body ? String(init.body) : null
    }));
  });
}
var __lnLibs = {
  '@libs/fetch': {
    fetchApi: __lnFetch,
    fetchText: function(u, i){ return __lnFetch(u, i).then(function(r){ return r.text(); }); },
    checkResponse: function(r){ if (!r.ok) throw new Error('HTTP ' + r.status); return r; }
  },
  'cheerio': globalThis.__lnHostLibs.cheerio,
  'dayjs': globalThis.__lnHostLibs.dayjs,
  'htmlparser2': globalThis.__lnHostLibs.htmlparser2,
  '@libs/novelStatus': { NovelStatus: { Unknown:'Unknown', Ongoing:'Ongoing',
    Completed:'Completed', Licensed:'Licensed',
    PublishingFinished:'Publishing Finished', Cancelled:'Cancelled',
    OnHiatus:'On Hiatus' } },
  '@libs/storage': { storage: { get: function(){ return undefined; },
    set: function(){}, delete: function(){} } },
  '@libs/filterInputs': { FilterTypes: { TextInput:'Text', Picker:'Picker',
    CheckboxGroup:'Checkbox', Switch:'Switch',
    ExcludableCheckboxGroup:'XCheckbox' } },
  '@libs/isAbsoluteUrl': { isAbsoluteUrl: function(u){
    return /^https?:\/\//.test(u || ''); } },
  '@libs/cookie': { getCookie: function(){ return Promise.resolve(''); },
    setCookie: function(){ return Promise.resolve(); } },
  '@libs/pluginError': { PluginError: Error, defaultPluginError: 'Error' },
  '@libs/defaultCover': { defaultCover: '' },
  '@libs/parseDate': { parseDate: function(d){ return d; } },
  '@libs/aes': {}, '@libs/utf8': {}, '@libs/webView': {}
};
globalThis.__lnRequire = function(id) {
  if (__lnLibs[id]) return __lnLibs[id];
  throw new Error('missing lib ' + id);
};
''';

class LnReaderHost {
  LnReaderHost({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;
  String? _hostBundle;
  final Map<String, String> _pluginCode = {};

  Future<List<LnPluginMeta>> bundledPlugins() async {
    final body = await rootBundle.loadString('assets/lnreader/index.json');
    return parseLnIndex(body)
        .where((p) => !lnPluginExcluded(p.name, p.id))
        .toList();
  }

  Future<String> _code(LnPluginMeta meta) async {
    final cached = _pluginCode[meta.id];
    if (cached != null) return cached;
    String code;
    try {
      code = await rootBundle.loadString(
        'assets/lnreader/plugins/${meta.id}.js',
      );
    } catch (_) {
      final res = await _client
          .get(Uri.parse(meta.url))
          .timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        throw StateError('plugin download HTTP ${res.statusCode}');
      }
      code = res.body;
    }
    if (code.length > 2 * 1024 * 1024) {
      throw StateError('plugin too large');
    }
    return _pluginCode[meta.id] = code;
  }

  /// Runs one plugin call in a fresh isolated runtime with a hard
  /// timeout; the runtime is always disposed.
  Future<dynamic> _call(
    LnPluginMeta meta,
    String expression, {
    Duration timeout = const Duration(seconds: 45),
  }) async {
    _hostBundle ??= await rootBundle.loadString('assets/lnreader/ln-host.js');
    final code = await _code(meta);
    final runtime = getJavascriptRuntime(xhr: false);
    try {
      runtime.onMessage('lnfetch', (dynamic args) {
        // flutter_js QuickJsRuntime2 already jsonDecodes the message:
        // args arrives as a Map, not a JSON string (v1.9.1 fix; the
        // old jsonDecode('$args') threw on every fetch).
        final req = args is Map
            ? Map<String, dynamic>.from(args)
            : jsonDecode('$args') as Map<String, dynamic>;
        _bridgeFetch(runtime, req);
        return null;
      });
      var result = runtime.evaluate(lnPolyfillPrelude);
      if (result.isError) {
        throw StateError('polyfill prelude: ${result.stringResult}');
      }
      result = runtime.evaluate(_hostBundle!);
      if (result.isError) {
        throw StateError('host bundle: ${result.stringResult}');
      }
      result = runtime.evaluate(lnPrelude);
      if (result.isError) {
        throw StateError('prelude: ${result.stringResult}');
      }
      result = runtime.evaluate('''
        var module = { exports: {} };
        var exports = module.exports;
        (function(require, module, exports) { $code
        })(globalThis.__lnRequire, module, exports);
        globalThis.__lnPlugin = module.exports.default;
        'ok';
      ''');
      if (result.isError) {
        throw StateError('plugin load: ${result.stringResult}');
      }
      // flutter_js evaluateAsync is synchronous evaluate() in disguise:
      // it returns '[object Promise]' unresolved (v1.9.1 root cause:
      // every plugin call failed). handlePromise pumps pending jobs
      // until the promise settles.
      final evalResult = await runtime
          .handlePromise(
            runtime.evaluate('''
            (async function() {
              try {
                var value = await ($expression);
                return JSON.stringify({ ok: true, value: value });
              } catch (e) {
                return JSON.stringify({ ok: false,
                  error: String(e && e.message || e) });
              }
            })();
          '''),
          )
          .timeout(timeout);
      if (evalResult.isError) {
        throw StateError(evalResult.stringResult);
      }
      final decoded = jsonDecode(evalResult.stringResult);
      if (decoded is Map && decoded['ok'] == true) return decoded['value'];
      throw StateError(
        decoded is Map ? '${decoded['error']}' : 'plugin failed',
      );
    } on TimeoutException {
      throw StateError('plugin timeout');
    } finally {
      runtime.dispose();
    }
  }

  Future<void> _bridgeFetch(
    JavascriptRuntime runtime,
    Map<String, dynamic> req,
  ) async {
    final id = req['id'];
    try {
      final headers = <String, String>{'User-Agent': _ua};
      final rawHeaders = req['headers'];
      if (rawHeaders is Map) {
        rawHeaders.forEach((k, v) => headers['$k'] = '$v');
      }
      final uri = Uri.parse('${req['url']}');
      final method = '${req['method'] ?? 'GET'}'.toUpperCase();
      final request = http.Request(method, uri)..headers.addAll(headers);
      if (req['body'] != null) request.body = '${req['body']}';
      final streamed = await _client
          .send(request)
          .timeout(const Duration(seconds: 25));
      final body = await streamed.stream.bytesToString();
      final payload = jsonEncode({
        'status': streamed.statusCode,
        'url': uri.toString(),
        'headers': streamed.headers,
        'body': body.length > 8 * 1024 * 1024
            ? body.substring(0, 8 * 1024 * 1024)
            : body,
      });
      runtime.evaluate('__lnResolve($id, ${jsonEncode(payload)})');
    } catch (e) {
      try {
        runtime.evaluate(
          '__lnResolve($id, ${jsonEncode(jsonEncode({'error': '$e'}))})',
        );
      } catch (_) {}
    }
  }

  NovelBook _book(LnPluginMeta meta, Map<dynamic, dynamic> raw) => NovelBook(
    id: 'lnreader:${meta.id}:${raw['path']}',
    title: '${raw['name'] ?? ''}',
    author: '${raw['author'] ?? ''}',
    description: '${raw['summary'] ?? ''}',
    coverUrl: '${raw['cover'] ?? ''}',
    language: meta.lang,
    kind: NovelSourceKind.lnreader,
    sourceLabel: meta.name,
    pluginId: meta.id,
    pluginPath: '${raw['path'] ?? ''}',
  );

  Future<List<NovelBook>> popular(LnPluginMeta meta, {int page = 1}) async {
    final value = await _call(
      meta,
      '__lnPlugin.popularNovels($page, '
      '{ showLatestNovels: false, filters: __lnPlugin.filters || {} })',
    );
    if (value is! List) return const [];
    return [
      for (final raw in value)
        if (raw is Map) _book(meta, raw),
    ].where((b) => b.title.isNotEmpty).toList();
  }

  Future<List<NovelBook>> search(LnPluginMeta meta, String query) async {
    final value = await _call(
      meta,
      '__lnPlugin.searchNovels(${jsonEncode(query)}, 1)',
    );
    if (value is! List) return const [];
    return [
      for (final raw in value)
        if (raw is Map) _book(meta, raw),
    ].where((b) => b.title.isNotEmpty).toList();
  }

  Future<({NovelBook book, List<LnChapterRef> chapters})> details(
    LnPluginMeta meta,
    NovelBook book,
  ) async {
    final value = await _call(
      meta,
      '__lnPlugin.parseNovel(${jsonEncode(book.pluginPath)})',
      timeout: const Duration(seconds: 60),
    );
    if (value is! Map) throw StateError('empty novel details');
    final chapters = <LnChapterRef>[];
    final rawChapters = value['chapters'];
    if (rawChapters is List) {
      for (final raw in rawChapters) {
        if (raw is Map) {
          chapters.add(
            LnChapterRef(
              name: '${raw['name'] ?? ''}',
              path: '${raw['path'] ?? ''}',
            ),
          );
        }
      }
    }
    final updated = NovelBook(
      id: book.id,
      title: '${value['name'] ?? book.title}',
      author: '${value['author'] ?? book.author}',
      description: '${value['summary'] ?? book.description}',
      coverUrl: '${value['cover'] ?? book.coverUrl}',
      language: meta.lang,
      kind: NovelSourceKind.lnreader,
      sourceLabel: meta.name,
      pluginId: meta.id,
      pluginPath: book.pluginPath,
      saved: book.saved,
      dateAdded: book.dateAdded,
      chapterCount: chapters.length,
    );
    return (book: updated, chapters: chapters);
  }

  Future<List<String>> chapterParagraphs(
    LnPluginMeta meta,
    String chapterPath,
  ) async {
    final value = await _call(
      meta,
      '__lnPlugin.parseChapter(${jsonEncode(chapterPath)})',
      timeout: const Duration(seconds: 60),
    );
    return lnHtmlToParagraphs('$value');
  }
}
