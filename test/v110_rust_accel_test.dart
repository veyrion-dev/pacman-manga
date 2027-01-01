import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pacman_manga/services/epub_parser.dart';
import 'package:pacman_manga/services/rust_core.dart';

void main() {
  group('v1.10 Rust acceleration fallbacks', () {
    test('search ranking + Arabic normalization (Dart fallback)', () {
      final titles = [
        'Solo Leveling',
        'مانجا المدرسة',
        'Leveling Up',
        'المدرسه الكبيرة',
      ];
      expect(dartSearchTitles(titles, 'المدرسة'), [3, 1]);
      expect(dartSearchTitles(titles, 'leveling'), [2, 0]);
      expect(searchTitlesFast(titles, 'المدرسة'), [3, 1]);
    });

    test('epub parse still works without the .so', () {
      final archive = Archive()
        ..addFile(
          ArchiveFile.string(
            'META-INF/container.xml',
            '<container><rootfile full-path="OEBPS/content.opf"/></container>',
          ),
        )
        ..addFile(
          ArchiveFile.string(
            'OEBPS/content.opf',
            '<package><metadata><dc:title>كتاب</dc:title></metadata>'
                '<manifest><item id="c1" href="ch1.xhtml" '
                'media-type="application/xhtml+xml"/></manifest>'
                '<spine><itemref idref="c1"/></spine></package>',
          ),
        )
        ..addFile(
          ArchiveFile.string(
            'OEBPS/ch1.xhtml',
            '<html><body><h1>الفصل الأول</h1><p>نص الرواية هنا.</p></body></html>',
          ),
        );
      final bytes = Uint8List.fromList(ZipEncoder().encode(archive));
      final book = parseEpub(bytes);
      expect(book.title, 'كتاب');
      expect(book.chapters.single.paragraphs.join(), contains('نص الرواية'));
    });

    test('rustAccel returns null (fallback) without native lib', () {
      expect(
        rustAccel('pm_cover_thumbnail', Uint8List.fromList([1, 2, 3])),
        isNull,
      );
    });
  });
}
