import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

final _idUnsafe = RegExp(r'[^A-Za-z0-9_.\-]');

/// [id] as an ASCII XML NCName, which EPUB content documents require of
/// `id` and which needs no escaping in an attribute or a URL fragment. Safe
/// ids pass through unchanged; any other UTF-16 unit becomes `_XXXX`, and a
/// result that does not start with a letter or `_` gets a `_` in front. Use
/// it on both sides (the `id=` and every `#fragment`) so links still land.
String safeXmlId(String id) {
  final s = id.replaceAllMapped(
    _idUnsafe,
    (m) => '_${m.group(0)!.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}',
  );
  return s.isNotEmpty && RegExp('[A-Za-z_]').hasMatch(s[0]) ? s : '_$s';
}

/// XML-escapes [s] and drops characters XML 1.0 forbids (C0 controls other
/// than tab/LF/CR, U+FFFE/U+FFFF; a lone surrogate becomes U+FFFD), so text
/// from any source yields well-formed XHTML.
String esc(String s, {bool attr = true}) {
  var clean = true;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c == 0x26 ||
        c == 0x3C ||
        c == 0x3E ||
        (attr && c == 0x22) ||
        c < 0x20 ||
        c >= 0xD800) {
      clean = false;
      break;
    }
  }
  if (clean) return s;
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    switch (c) {
      case 0x26:
        out.write('&amp;');
      case 0x3C:
        out.write('&lt;');
      case 0x3E:
        out.write('&gt;');
      case 0x22 when attr:
        out.write('&quot;');
      case 0x09 || 0x0A || 0x0D:
        out.writeCharCode(c);
      case < 0x20:
        break; // forbidden in XML 1.0
      case >= 0xD800 && <= 0xDBFF:
        if (i + 1 < s.length) {
          final d = s.codeUnitAt(i + 1);
          if (d >= 0xDC00 && d <= 0xDFFF) {
            out
              ..writeCharCode(c)
              ..writeCharCode(d);
            i++;
            break;
          }
        }
        out.write('�');
      case >= 0xDC00 && <= 0xDFFF:
        out.write('�');
      case 0xFFFE || 0xFFFF:
        break;
      default:
        out.writeCharCode(c);
    }
  }
  return out.toString();
}

final _langTag = RegExp(r'^[A-Za-z]{2,3}(-[A-Za-z0-9]{1,8})*$');

/// A BCP 47 tag we can put in the OPF, or null for junk such as "English".
String? cleanLanguage(String? lang) {
  if (lang == null) return null;
  final t = lang.trim().replaceAll('_', '-');
  if (_langTag.hasMatch(t)) return t;
  return switch (t.toLowerCase()) {
    'english' => 'en',
    'russian' || 'русский' => 'ru',
    'french' || 'français' => 'fr',
    'german' || 'deutsch' => 'de',
    'spanish' || 'español' => 'es',
    'italian' => 'it',
    'portuguese' => 'pt',
    'japanese' => 'ja',
    'chinese' => 'zh',
    _ => null,
  };
}

/// One XHTML content document. [css] are hrefs relative to the document.
String xhtmlPage(
  String title,
  String body, {
  String lang = 'und',
  List<String> css = const [],
}) {
  final t = title.trim().isEmpty ? 'Untitled' : title.trim();
  final links = css
      .map((h) => '<link rel="stylesheet" type="text/css" href="${esc(h)}"/>\n')
      .join();
  return '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE html>\n'
      '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="$lang" lang="$lang">\n'
      '<head>\n<title>${esc(t)}</title>\n$links</head>\n<body>\n$body\n</body>\n</html>\n';
}

// ------------------------------------------------------- HTML → XHTML

const _void = {'br', 'hr', 'img', 'wbr', 'col'};
const _drop = {
  'script',
  'style',
  'iframe',
  'object',
  'embed',
  'form',
  'input',
  'button',
  'select',
  'textarea',
  'head',
  'title',
  'meta',
  'link',
  'base',
  'noscript',
  'svg',
  'math',
  'audio',
  'video',
  'canvas',
  'frame',
  'frameset',
  'applet',
  'param',
  'source',
  'track',
  'template',
  'area',
  'map',
};
const _rename = {
  'strike': 's',
  'tt': 'code',
  'big': 'span',
  'acronym': 'abbr',
  'listing': 'pre',
  'xmp': 'pre',
  'plaintext': 'pre',
  'dir': 'ul',
  'menu': 'ul',
  'center': 'div',
};
const _allowed = {
  'a',
  'abbr',
  'address',
  'article',
  'aside',
  'b',
  'bdi',
  'bdo',
  'blockquote',
  'br',
  'caption',
  'cite',
  'code',
  'col',
  'colgroup',
  'dd',
  'del',
  'dfn',
  'div',
  'dl',
  'dt',
  'em',
  'figcaption',
  'figure',
  'footer',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'header',
  'hr',
  'i',
  'img',
  'ins',
  'kbd',
  'li',
  'main',
  'mark',
  'nav',
  'ol',
  'p',
  'pre',
  'q',
  'rp',
  'rt',
  'ruby',
  's',
  'samp',
  'section',
  'small',
  'span',
  'strong',
  'sub',
  'sup',
  'table',
  'tbody',
  'td',
  'tfoot',
  'th',
  'thead',
  'time',
  'tr',
  'u',
  'ul',
  'var',
  'wbr',
};
const _global = {'id', 'class', 'title', 'lang', 'dir', 'style'};
const _perElement = {
  'a': {'href'},
  'img': {'src', 'alt', 'width', 'height'},
  'td': {'colspan', 'rowspan'},
  'th': {'colspan', 'rowspan'},
  'ol': {'start'},
  'col': {'span'},
  'colgroup': {'span'},
  'q': {'cite'},
  'blockquote': {'cite'},
  'time': {'datetime'},
};
const _blockAlign = {
  'p',
  'div',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'td',
  'th',
  'blockquote',
  'li',
};
final _length = RegExp(r'^-?\d+(\.\d+)?(em|ex|pt|px|%)?$');
final _digits = RegExp(r'^\d+$');

/// Tag-soup HTML (MOBI7 markup) → well-formed XHTML body markup that the
/// EPUB 3 schema accepts: the html5 tree builder parses it, then only
/// whitelisted elements and attributes are written back as XML. Obsolete
/// presentational markup becomes CSS (`align`, MOBI7's `width`/`height`
/// indents). Scripts, handlers and `javascript:` URLs are dropped. [ids]
/// collects every id written, and a duplicate is dropped.
String htmlToXhtmlBody(String html, {Set<String>? ids}) {
  final seen = ids ?? <String>{};
  final frag = html_parser.parseFragment(html);
  final out = StringBuffer();
  void walk(dom.Node n) {
    if (n is dom.Text) {
      out.write(esc(n.data, attr: false));
      return;
    }
    if (n is dom.DocumentFragment) {
      n.nodes.forEach(walk);
      return;
    }
    if (n is! dom.Element) return;
    final src = (n.localName ?? 'span').toLowerCase();
    if (_drop.contains(src)) return;
    final tag = _rename[src] ?? src;
    if (!_allowed.contains(tag) ||
        n.namespaceUri != 'http://www.w3.org/1999/xhtml') {
      n.nodes.forEach(walk); // mbp:nu, font, blink, …: keep the content
      return;
    }
    final attrs = <String, String>{};
    final style = <String>[];
    if (src == 'center') style.add('text-align: center');
    final allowed = _perElement[tag] ?? const <String>{};
    n.attributes.forEach((k, v) {
      final name = k.toString().toLowerCase();
      final value = v.trim();
      if (name == 'align' && _blockAlign.contains(tag)) {
        if (const {
          'left',
          'right',
          'center',
          'justify',
        }.contains(value.toLowerCase())) {
          style.add('text-align: ${value.toLowerCase()}');
        }
        return;
      }
      if (tag != 'img' &&
          (name == 'width' || name == 'height') &&
          _length.hasMatch(value)) {
        // MOBI7: <p width="2em"> is a first-line indent, height a top margin.
        // A negative width is a hanging indent (text-indent plus the matching
        // left margin), as Mobipocket/Kindle render it. A bare number is px.
        final css = RegExp(r'\d$').hasMatch(value) ? '${value}px' : value;
        if (name == 'height') {
          style.add('margin-top: $css');
        } else if (css.startsWith('-')) {
          style.add('text-indent: $css');
          style.add('margin-left: ${css.substring(1)}');
        } else {
          style.add('text-indent: $css');
        }
        return;
      }
      if (name == 'name' && tag == 'a') {
        if (!n.attributes.containsKey('id')) attrs['id'] = value;
        return;
      }
      if (!_global.contains(name) && !allowed.contains(name)) return;
      if ((name == 'width' ||
              name == 'height' ||
              name == 'colspan' ||
              name == 'rowspan' ||
              name == 'span' ||
              name == 'start') &&
          !_digits.hasMatch(value)) {
        return;
      }
      if ((name == 'href' || name == 'src' || name == 'cite') &&
          RegExp(
            r'^\s*(javascript|vbscript):',
            caseSensitive: false,
          ).hasMatch(value)) {
        return;
      }
      if (name == 'style') {
        if (value.isNotEmpty) style.add(value.replaceAll(RegExp(r';\s*$'), ''));
        return;
      }
      attrs[name] = name == 'id' ? value.replaceAll(RegExp(r'\s'), '') : v;
    });
    final id = attrs['id'];
    if (id != null && (id.isEmpty || !seen.add(id))) attrs.remove('id');
    if (tag == 'img') {
      if (!attrs.containsKey('src')) return; // an image with nothing to show
      attrs.putIfAbsent('alt', () => '');
    }
    if (style.isNotEmpty) attrs['style'] = style.join('; ');
    out.write('<$tag');
    attrs.forEach((k, v) => out.write(' $k="${esc(v)}"'));
    if (_void.contains(tag)) {
      out.write('/>');
    } else {
      out.write('>');
      n.nodes.forEach(walk);
      out.write('</$tag>');
    }
  }

  walk(frag);
  return out.toString();
}

/// Strips tags and collapses whitespace: HTML descriptions → plain text.
String plainText(String html) => html
    .replaceAll(RegExp(r'<[^>]*>'), ' ')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
