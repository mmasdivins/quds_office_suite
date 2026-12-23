import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_mime/quds_mail_mime.dart';
import 'package:quds_mail_ui/quds_mail_ui.dart';

import 'fixtures/mail_fixture.dart';

MailParseResult _htmlResult(String html) {
  final message = MailMessage(
    raw: MailBytes(Uint8List.fromList(utf8.encode(html))),
    envelope: MailEnvelope(
      subject: 'Formatted message',
      from: const [MailAddress('sender@example.test')],
      to: const [MailAddress('reader@example.test')],
    ),
    body: MailBody(html: html, plainText: 'Plain fallback'),
  );
  return MailParseResult(status: MailParseStatus.complete, message: message);
}

void main() {
  test('plain text normalizes CRLF without flattening paragraphs', () {
    final message = MailMessage(
      raw: MailBytes(Uint8List.fromList(utf8.encode('raw'))),
      envelope: MailEnvelope(subject: 'Plain'),
      body: const MailBody(
        plainText:
            'Antwort zur Anzeige\r\n\r\nHallo,\r\n'
            'sie können das Labor haben.\r\n\r\nViele Grüße',
      ),
    );
    final plain = buildMailPresentation(
      MailParseResult(status: MailParseStatus.complete, message: message),
      preferHtml: false,
    );
    expect(plain.bodyText, contains('Anzeige\n\nHallo,\n'));
    expect(plain.bodyText, contains('haben.\n\nViele Grüße'));
    expect(plain.bodyText, isNot(contains('\r')));
  });

  test('sanitizes active HTML but keeps safe table formatting and images', () {
    final presentation = buildMailPresentation(
      _htmlResult('''
<!doctype html><html><head>
<style>.hero { color: #123456; background-image: url(https://tracker.test/bg) }</style>
</head><body>
<script>alert(1)</script>
<div class="hero" onclick="steal()">Hello <b>world</b></div>
<table style="border-collapse:collapse; position:fixed">
<tr><td style="padding:4px">Cell</td></tr></table>
<img src="cid:logo@example" alt="Logo">
<img src="https://tracker.test/pixel.gif" alt="Pixel">
<a href="javascript:alert(2)">bad</a>
<a href="https://example.test/path">good</a>
<form><input value="secret"></form>
</body></html>
'''),
      preferHtml: true,
    );
    final safe = presentation.safeHtml;
    expect(safe, isNotNull);
    expect(safe, contains('<table'));
    expect(safe, contains('<td'));
    expect(safe, contains('data-mail-cid="logo@example"'));
    expect(safe, contains('data-mail-remote="https://tracker.test/pixel.gif"'));
    expect(safe, contains('href="https://example.test/path"'));
    expect(safe, isNot(contains('<script')));
    expect(safe, isNot(contains('onclick')));
    expect(safe, isNot(contains('javascript:')));
    expect(safe, isNot(contains('<form')));
    expect(safe, isNot(contains('src=')));
    expect(safe, isNot(contains('background-image')));
    expect(safe, isNot(contains('position:fixed')));
  });

  test('deep transactional HTML is sanitized rather than rejected', () {
    final presentation = buildMailPresentation(
      _htmlResult(
        '${'<div>' * 100}<p>Deep Amazon-style table content</p>${'</div>' * 100}',
      ),
      preferHtml: true,
    );
    expect(presentation.rejected, isFalse);
    expect(presentation.safeHtml, isNotNull);
    expect(presentation.safeHtml, contains('Deep Amazon-style table content'));
    expect(
      presentation.diagnostics.where(
        (item) => item.code == MailDiagnosticCode.renderLimit,
      ),
      isEmpty,
    );
  });

  testWidgets('standalone RTF renders formatted text and a table grid', (
    tester,
  ) async {
    final result = const QudsMimeCodec().parse(
      Uint8List.fromList(
        ascii.encode(
          'Subject: RTF fixture\r\nContent-Type: text/rtf\r\n\r\n'
          r'{\rtf1\ansi {\b Formatted RTF}\par'
          r'{\trowd\trhdr\cellx1800\cellx3600'
          r'\pard\intbl Item\cell Total\cell\row}'
          r'{\trowd\cellx1800\cellx3600'
          r'\pard\intbl Apples\cell 25.00\cell\row}'
          r'\pard A closing paragraph}',
        ),
      ),
    );
    final controller = MailReaderController(result: result, preferHtml: true);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MailMessageView(controller: controller, richHtml: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(MailHtmlMessageBody), findsOneWidget);
    expect(
      controller.presentation.safeHtml,
      contains('<strong>Formatted RTF</strong>'),
    );
    expect(
      find.textContaining('A closing paragraph', findRichText: true),
      findsWidgets,
    );
    expect(controller.presentation.safeHtml, contains('<table'));
    final item = tester.getTopLeft(find.text('Item', findRichText: true));
    final total = tester.getTopLeft(find.text('Total', findRichText: true));
    final apples = tester.getTopLeft(find.text('Apples', findRichText: true));
    expect(total.dx, greaterThan(item.dx));
    expect(total.dy, closeTo(item.dy, 1));
    expect(apples.dy, greaterThan(item.dy));
    expect(result.message!.attachments, isEmpty);
  });

  testWidgets('RTF row and column spans align with the following cells', (
    tester,
  ) async {
    final result = const QudsMimeCodec().parse(
      Uint8List.fromList(
        ascii.encode(
          'Subject: Merged cells\r\nContent-Type: text/rtf\r\n\r\n'
          r'{\rtf1'
          r'{\trowd\clvmgf\cellx3600\cellx5400\intbl Group\cell Upper\cell\row}'
          r'{\trowd\clvmrg\cellx3600\cellx5400\intbl\cell Lower\cell\row}'
          r'{\trowd\cellx1800\cellx3600\cellx5400\intbl Left\cell Middle\cell Right\cell\row}}',
        ),
      ),
    );
    final controller = MailReaderController(result: result, preferHtml: true);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MailMessageView(controller: controller, richHtml: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      controller.presentation.safeHtml,
      contains('colspan="2" rowspan="2"'),
    );
    Offset location(String text) =>
        tester.getTopLeft(find.text(text, findRichText: true));
    expect(location('Upper').dx, closeTo(location('Lower').dx, 1));
    expect(location('Upper').dx, closeTo(location('Right').dx, 1));
    expect(location('Middle').dx, lessThan(location('Upper').dx));
    expect(location('Lower').dy, greaterThan(location('Upper').dy));
    expect(location('Right').dy, greaterThan(location('Lower').dy));
    expect(find.text('Group', findRichText: true), findsOneWidget);
  });

  testWidgets('an admitted remote image replaces its placeholder', (
    tester,
  ) async {
    final controller = MailReaderController(
      result: _htmlResult(
        '<p>Photo</p>'
        '<img src="https://images.test/photo.png" alt="photo">',
      ),
      preferHtml: true,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MailMessageView(controller: controller, richHtml: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('External image blocked'), findsOneWidget);
    final uri = controller.presentation.remoteImageUrls.single;
    expect(
      controller.addImages([
        MailInlineImage(
          attachment: byteAttachment(
            partPath: 'remote:$uri',
            mediaType: 'image/png',
            bytes: onePixelPng(),
          ),
          width: 1,
          height: 1,
        ),
      ]),
      1,
    );
    await tester.pumpAndSettle();
    expect(find.text('External image blocked'), findsNothing);
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('blocked images fit into very narrow table cells', (
    tester,
  ) async {
    final presentation = buildMailPresentation(
      _htmlResult(
        '<table><tr>'
        '${'<td><img src="https://images.example/a.png"></td>' * 4}'
        '</tr></table>',
      ),
      preferHtml: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 120,
              child: MailHtmlMessageBody(presentation: presentation),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.image_outlined), findsNWidgets(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('image follows text order and authored size in a table cell', (
    tester,
  ) async {
    final controller = MailReaderController(
      result: mailFixture(
        html:
            '<table><tr><td>Before '
            '<img src="cid:logo%40example" width="36" alt="Logo"> after.'
            '</td></tr></table>',
        attachments: [
          byteAttachment(
            cid: 'logo@example',
            mediaType: 'image/png',
            bytes: onePixelPng(),
          ),
        ],
      ),
      preferHtml: true,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MailMessageView(controller: controller, richHtml: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(Image)), const Size(36, 36));
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is RichText &&
            widget.text.toPlainText().contains('Before \uFFFC after.'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('admitted image scales and centers in a narrow view', (
    tester,
  ) async {
    final controller = MailReaderController(
      result: mailFixture(
        html:
            '<p><img src="cid:logo@example" width="400" '
            'style="display:block;max-width:50%;height:auto;margin:0 auto" '
            'alt="Logo"></p>',
        attachments: [
          byteAttachment(
            cid: 'logo@example',
            mediaType: 'image/png',
            bytes: onePixelPng(),
          ),
        ],
      ),
      preferHtml: true,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: MailMessageView(controller: controller, richHtml: true),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final image = tester.getRect(find.byType(Image));
    final body = tester.getRect(find.byKey(const ValueKey('mail-rich-body')));
    expect(image.width, closeTo(body.width / 2, 1));
    expect(image.height, image.width);
    expect(image.center.dx, closeTo(body.center.dx, 1));
  });

  testWidgets('rich HTML offers explicit remote-image loading', (tester) async {
    var loaded = 0;
    final controller = MailReaderController(
      result: _htmlResult(
        '<p>Hello <strong>formatted</strong> mail.</p>'
        '<img src="https://tracker.test/pixel.gif" alt="blocked">',
      ),
      preferHtml: true,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MailMessageView(
            controller: controller,
            richHtml: true,
            onLoadRemoteImages: () => loaded++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mail-rich-body')), findsOneWidget);
    expect(find.text('Load external image'), findsOneWidget);
    await tester.tap(find.text('Load external image'));
    expect(loaded, 1);
    expect(find.byKey(const ValueKey('mail-copy')), findsOneWidget);
  });

  /// The style of the text that contains [text].
  TextStyle styleOf(WidgetTester tester, String text) {
    TextStyle? found;
    void walk(InlineSpan span, TextStyle? inherited) {
      final style = inherited?.merge(span.style) ?? span.style;
      if (span is! TextSpan) return;
      if (span.text?.contains(text) ?? false) found = style;
      for (final child in span.children ?? const <InlineSpan>[]) {
        walk(child, style);
      }
    }

    for (final rich in tester.widgetList<RichText>(
      find.descendant(
        of: find.byKey(const ValueKey('mail-rich-body')),
        matching: find.byType(RichText),
      ),
    )) {
      walk(rich.text, null);
    }
    return found!;
  }

  Future<MailReaderController> show(
    WidgetTester tester,
    String html, {
    Brightness brightness = Brightness.light,
  }) async {
    final controller = MailReaderController(result: _htmlResult(html));
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Scaffold(
          body: MailMessageView(controller: controller, richHtml: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets('highlights from inline styles and style sheets are shown', (
    tester,
  ) async {
    await show(tester, '''
<style><!--
@import url(https://tracker.test/a.css);
@media print { span.mark { background: lime } }
/* Outlook */ p.MsoNormal, span.mark
  { mso-style-name: x; color: #112233; background: yellow !important }
.mark { color: red; font-weight: bold }
.image { background: url(https://tracker.test/bg) }
--></style>
<p><span style="background:yellow;mso-highlight:yellow">Inline</span>
<span class="mark">Sheet</span>
<span class="mark" style="background-color:lime">Own</span>
<span class="image">Image</span></p>''');
    const yellow = Color(0xffffff00);
    expect(styleOf(tester, 'Inline').background?.color, yellow);
    final sheet = styleOf(tester, 'Sheet');
    expect(sheet.background?.color, yellow);
    expect(sheet.color, const Color(0xff112233));
    expect(sheet.fontWeight, FontWeight.bold);
    expect(styleOf(tester, 'Own').background?.color, const Color(0xff00ff00));
    expect(styleOf(tester, 'Image').background?.color, isNull);
  });

  testWidgets('formatted mail stays readable in a dark theme', (tester) async {
    await show(
      tester,
      '<p>Normal <span style="background:yellow">Marked</span></p>',
      brightness: Brightness.dark,
    );
    expect(styleOf(tester, 'Normal').color!.computeLuminance(), lessThan(.1));
    expect(styleOf(tester, 'Marked').color!.computeLuminance(), lessThan(.1));
  });

  testWidgets('finding text in a formatted mail uses the text view', (
    tester,
  ) async {
    final controller = await show(tester, '<p>Formatted</p>');
    expect(controller.contentMode, MailReaderContentMode.html);
    await tester.tap(find.byKey(const ValueKey('mail-find')));
    await tester.pumpAndSettle();
    expect(controller.contentMode, MailReaderContentMode.plain);
    expect(find.byType(MailSelectionSurface), findsOneWidget);
  });
}
