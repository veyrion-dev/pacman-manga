import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pacman_manga/services/lnreader_host.dart';

void main() {
  test('polyfill fills Node/web globals QuickJS lacks', () {
    for (final g in [
      'Buffer',
      'process',
      'global',
      'setTimeout',
      'clearTimeout',
      'TextEncoder',
      'TextDecoder',
      'URL',
      'atob',
      'btoa',
      'crypto',
    ]) {
      expect(lnPolyfillPrelude, contains(g), reason: g);
    }
    // Only fills gaps: native flutter_js setTimeout is kept.
    expect(lnPolyfillPrelude, contains("typeof g.setTimeout === 'undefined'"));
    expect(lnPolyfillPrelude, contains('static isBuffer'));
    expect(lnPolyfillPrelude, contains('static from'));
  });

  test('polyfill evaluated before host bundle', () {
    final src = File('lib/services/lnreader_host.dart').readAsStringSync();
    expect(
      src.indexOf('evaluate(lnPolyfillPrelude)'),
      lessThan(src.indexOf('evaluate(_hostBundle!)')),
    );
  });
}
