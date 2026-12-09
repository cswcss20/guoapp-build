import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../../models.dart';

/// EPUB 解析器（純 Dart）：解壓 ZIP，經 META-INF/container.xml 搵
/// OPF，再按 manifest＋spine 順序抽每章嘅段落。唔做 PDF。
/// 每章文字上限約 512KB（同 Go 小說章節規則一致），超咗截斷。
class EpubBook {
  const EpubBook({
    required this.title,
    required this.chapters,
  });

  final String title;
  final List<NovelChapter> chapters;

  /// 章節文字上限（字節計，截斷時保留完整 UTF-8 字元）。
  static const int maxChapterBytes = 512 * 1024;

  static EpubBook parse(List<int> bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final files = <String, List<int>>{};
    for (final file in archive.files) {
      if (file.isFile) {
        files[_normalizePath(file.name)] = file.content as List<int>;
      }
    }
    if (files.isEmpty) {
      throw const FormatException('EPUB 文件为空');
    }
    final opfPath = _findOpfPath(files);
    final opfDir = _dirOf(opfPath);
    final opfText = utf8.decode(files[opfPath]!);
    final opf = XmlDocument.parse(opfText);
    final title = _bookTitle(opf);
    final manifest = <String, String>{};
    for (final item in opf.findAllElements('item')) {
      final id = item.getAttribute('id');
      final href = item.getAttribute('href');
      if (id != null && href != null && href.isNotEmpty) {
        manifest[id] = _normalizePath(_resolveHref(opfDir, href));
      }
    }
    final chapters = <NovelChapter>[];
    final spine = opf.findAllElements('spine').firstOrNull;
    if (spine != null) {
      var index = 0;
      for (final ref in spine.findAllElements('itemref')) {
        final idref = ref.getAttribute('idref');
        final href = idref == null ? null : manifest[idref];
        if (href == null || !files.containsKey(href)) {
          continue;
        }
        index++;
        chapters.add(
          _parseChapter(
            files[href]!,
            index: index,
            nextId: '',
            prevId: '',
          ),
        );
      }
    }
    // 無 spine 時退化：按檔名排序，全部 XHTML 當章節。
    if (chapters.isEmpty) {
      final hrefs = manifest.values
          .where((href) => files.containsKey(href) && _isXhtml(href))
          .toList()
        ..sort();
      var index = 0;
      for (final href in hrefs) {
        index++;
        chapters.add(
          _parseChapter(
            files[href]!,
            index: index,
            nextId: '',
            prevId: '',
          ),
        );
      }
    }
    if (chapters.isEmpty) {
      throw const FormatException('EPUB 中没有可阅读的章节');
    }
    // 補前後章 id：小說閱讀器用 nextId/prevId 做章節切換。
    for (var i = 0; i < chapters.length; i++) {
      chapters[i] = NovelChapter(
        title: chapters[i].title,
        paragraphs: chapters[i].paragraphs,
        nextId: i + 1 < chapters.length ? 'epub:${i + 2}' : '',
        prevId: i > 0 ? 'epub:$i' : '',
      );
    }
    return EpubBook(title: title, chapters: chapters);
  }

  static String _normalizePath(String path) {
    final parts = <String>[];
    for (final part in path.split('/')) {
      if (part.isEmpty || part == '.') {
        continue;
      }
      if (part == '..') {
        if (parts.isNotEmpty) {
          parts.removeLast();
        }
        continue;
      }
      parts.add(part);
    }
    return parts.join('/');
  }

  static String _dirOf(String path) {
    final index = path.lastIndexOf('/');
    return index < 0 ? '' : path.substring(0, index);
  }

  static String _resolveHref(String dir, String href) {
    final clean = href.split('#').first.split('?').first;
    if (clean.startsWith('/')) {
      return clean.substring(1);
    }
    if (dir.isEmpty) {
      return clean;
    }
    return '$dir/$clean';
  }

  static bool _isXhtml(String href) {
    final lower = href.toLowerCase();
    return lower.endsWith('.xhtml') || lower.endsWith('.html') || lower.endsWith('.htm');
  }

  static String _findOpfPath(Map<String, List<int>> files) {
    final container = files['META-INF/container.xml'];
    if (container != null) {
      try {
        final doc = XmlDocument.parse(utf8.decode(container));
        for (final rootfile in doc.findAllElements('rootfile')) {
          final fullPath = rootfile.getAttribute('full-path');
          if (fullPath != null && fullPath.isNotEmpty) {
            final normalized = _normalizePath(fullPath);
            if (files.containsKey(normalized)) {
              return normalized;
            }
          }
        }
      } catch (_) {
        // container.xml 壞咗就跌去下面掃描。
      }
    }
    // 退化：搵第一個 .opf。
    final opfs = files.keys.where((name) => name.toLowerCase().endsWith('.opf')).toList()
      ..sort();
    if (opfs.isNotEmpty) {
      return opfs.first;
    }
    throw const FormatException('EPUB 中找不到 OPF 描述文件');
  }

  static String _bookTitle(XmlDocument opf) {
    for (final element in opf.findAllElements('title')) {
      final text = element.innerText.trim();
      if (text.isNotEmpty) {
        return text;
      }
    }
    return '';
  }

  static NovelChapter _parseChapter(
    List<int> bytes, {
    required int index,
    required String nextId,
    required String prevId,
  }) {
    final raw = utf8.decode(bytes);
    String title = '';
    final paragraphs = <String>[];
    try {
      final document = XmlDocument.parse(raw);
      for (final element in document.findAllElements('title')) {
        final text = _cleanText(element.innerText);
        if (text.isNotEmpty) {
          title = text;
          break;
        }
      }
      if (title.isEmpty) {
        for (final name in ['h1', 'h2', 'h3']) {
          final heading = document.findAllElements(name).firstOrNull;
          if (heading != null) {
            final text = _cleanText(heading.innerText);
            if (text.isNotEmpty) {
              title = text;
              break;
            }
          }
        }
      }
      for (final p in document.findAllElements('p')) {
        final text = _cleanText(p.innerText);
        if (text.isNotEmpty) {
          paragraphs.add(text);
        }
      }
      if (paragraphs.isEmpty) {
        // 無 <p> 時退化：成段 body 文字按空行切。
        final body = document.findAllElements('body').firstOrNull;
        if (body != null) {
          for (final chunk in body.innerText.split(RegExp(r'\n\s*\n'))) {
            final text = _cleanText(chunk);
            if (text.isNotEmpty) {
              paragraphs.add(text);
            }
          }
        }
      }
    } on FormatException {
      // XHTML 有 XML 未定義嘅實體（例如 &nbsp;）時解析失敗，
      // 退化用正則抽標題同 <p> 段落。
      title = _regexFirstTag(raw, ['title', 'h1', 'h2', 'h3']);
      paragraphs.addAll(_regexParagraphs(raw));
    }
    if (paragraphs.isEmpty) {
      // 呢章無文字（例如純圖頁）：留空章，閱讀器照顯示標題。
      paragraphs.add('');
    }
    if (title.isEmpty) {
      title = '第 $index 章';
    }
    return NovelChapter(
      title: _truncateText(title, index: index),
      paragraphs: _truncateParagraphs(paragraphs),
      nextId: nextId,
      prevId: prevId,
    );
  }

  static String _regexFirstTag(String raw, List<String> names) {
    for (final name in names) {
      final match = RegExp(
        '<$name[^>]*>(.*?)</$name>',
        caseSensitive: false,
        dotAll: true,
      ).firstMatch(raw);
      if (match != null) {
        final text = _cleanText(_stripTags(_decodeEntities(match.group(1)!)));
        if (text.isNotEmpty) {
          return text;
        }
      }
    }
    return '';
  }

  static List<String> _regexParagraphs(String raw) {
    final paragraphs = <String>[];
    for (final match in RegExp(
      r'<p[^>]*>(.*?)</p>',
      caseSensitive: false,
      dotAll: true,
    ).allMatches(raw)) {
      final text = _cleanText(_stripTags(_decodeEntities(match.group(1)!)));
      if (text.isNotEmpty) {
        paragraphs.add(text);
      }
    }
    return paragraphs;
  }

  static String _stripTags(String text) =>
      text.replaceAll(RegExp(r'<[^>]*>'), '');

  static String _decodeEntities(String text) {
    var decoded = text
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&copy;', '©')
        .replaceAll('&reg;', '®')
        .replaceAll('&mdash;', '—')
        .replaceAll('&ndash;', '–')
        .replaceAll('&hellip;', '…')
        .replaceAll('&lsquo;', '‘')
        .replaceAll('&rsquo;', '’')
        .replaceAll('&ldquo;', '“')
        .replaceAll('&rdquo;', '”');
    decoded = decoded.replaceAllMapped(
      RegExp(r'&#(\d+);'),
      (match) => String.fromCharCode(int.parse(match.group(1)!)),
    );
    decoded = decoded.replaceAllMapped(
      RegExp(r'&#x([0-9a-fA-F]+);'),
      (match) => String.fromCharCode(int.parse(match.group(1)!, radix: 16)),
    );
    return decoded;
  }

  static String _cleanText(String text) =>
      text.replaceAll(RegExp(r'\s+'), ' ').trim();

  static String _truncateText(String text, {required int index}) {
    if (utf8.encode(text).length <= maxChapterBytes) {
      return text;
    }
    return '第 $index 章';
  }

  static List<String> _truncateParagraphs(List<String> paragraphs) {
    var bytes = 0;
    final kept = <String>[];
    for (final paragraph in paragraphs) {
      final size = utf8.encode(paragraph).length;
      if (kept.isNotEmpty && bytes + size > maxChapterBytes) {
        break;
      }
      kept.add(paragraph);
      bytes += size;
    }
    return kept.isEmpty ? paragraphs.take(1).toList() : kept;
  }
}
