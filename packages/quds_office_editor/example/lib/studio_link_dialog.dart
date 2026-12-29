import 'package:flutter/material.dart';
import 'package:quds_office_editor/quds_office_editor.dart';

import 'studio_strings.dart';

enum StudioLinkKind { web, file, bookmark }

typedef StudioLink = ({String text, WmlHyperlink link});

/// Asks for a link; [text] is what is selected in the document.
Future<StudioLink?> showStudioLinkDialog(
  BuildContext context, {
  required StudioLinkKind kind,
  required String text,
  required List<WmlHeadingRef> headings,
  required String Function(String en, String de, String ar) t,
}) => showDialog<StudioLink>(
  context: context,
  builder: (_) =>
      _StudioLinkDialog(kind: kind, text: text, headings: headings, t: t),
);

class _StudioLinkDialog extends StatefulWidget {
  const _StudioLinkDialog({
    required this.kind,
    required this.text,
    required this.headings,
    required this.t,
  });

  final StudioLinkKind kind;
  final String text;
  final List<WmlHeadingRef> headings;
  final String Function(String en, String de, String ar) t;

  @override
  State<_StudioLinkDialog> createState() => _StudioLinkDialogState();
}

class _StudioLinkDialogState extends State<_StudioLinkDialog> {
  late final _text = TextEditingController(text: widget.text);
  final _target = TextEditingController();

  bool get _toHeading => widget.kind == StudioLinkKind.bookmark;

  @override
  void initState() {
    super.initState();
    if (_toHeading && widget.headings.isNotEmpty) {
      _choose(widget.headings.first);
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _target.dispose();
    super.dispose();
  }

  void _choose(WmlHeadingRef heading) {
    // A text of one's own stays.
    if (_text.text.trim().isEmpty ||
        widget.headings.any((other) => other.text == _text.text)) {
      _text.text = heading.text;
    }
    _target.text = WordLink.headingBookmark(heading.text, heading.level);
  }

  void _insert() {
    final target = _target.text.trim();
    if (target.isEmpty) return;
    final link = switch (widget.kind) {
      StudioLinkKind.web => WmlHyperlink(
        // As one types it: example.org
        url: RegExp(r'^[\w-]+(\.[\w-]+)+([/?#:]|$)').hasMatch(target)
            ? 'https://$target'
            : target,
      ),
      StudioLinkKind.file => WmlHyperlink(file: target),
      StudioLinkKind.bookmark => WmlHyperlink.fromTarget(target),
    };
    final text = _text.text.trim();
    Navigator.pop(
      context,
      link == null ? null : (text: text.isEmpty ? target : text, link: link),
    );
  }

  Widget _headingMenu() => MenuAnchor(
    menuChildren: [
      for (final heading in widget.headings)
        MenuItemButton(
          onPressed: () => _choose(heading),
          child: Padding(
            padding: EdgeInsetsDirectional.only(
              start: 12.0 * (heading.level - 1).clamp(0, 5),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: Text(heading.text, overflow: TextOverflow.ellipsis),
            ),
          ),
        ),
    ],
    builder: (context, menu, _) => IconButton(
      key: const ValueKey('studio-link-headings'),
      tooltip: widget.t(
        'Choose a heading',
        'Überschrift wählen',
        'اختيار عنوان',
      ),
      icon: const Icon(Icons.arrow_drop_down),
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    return AlertDialog(
      title: Text(switch (widget.kind) {
        StudioLinkKind.web => t(
          'Web link',
          StudioStrings.de('Web link'),
          'رابط ويب',
        ),
        StudioLinkKind.file => t(
          'File link',
          StudioStrings.de('File link'),
          'رابط ملف',
        ),
        StudioLinkKind.bookmark => t(
          'Document reference',
          StudioStrings.de('Document reference'),
          'مرجع داخل المستند',
        ),
      }),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              TextField(
                controller: _text,
                decoration: InputDecoration(
                  labelText: t('Text', StudioStrings.de('Text'), 'النص'),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('studio-link-target'),
                controller: _target,
                autofocus: !_toHeading,
                keyboardType: widget.kind == StudioLinkKind.web
                    ? TextInputType.url
                    : null,
                onSubmitted: (_) => _insert(),
                decoration: InputDecoration(
                  hintText: widget.kind == StudioLinkKind.web
                      ? 'https://example.org'
                      : null,
                  suffixIcon: _toHeading && widget.headings.isNotEmpty
                      ? _headingMenu()
                      : null,
                  labelText: switch (widget.kind) {
                    StudioLinkKind.web => t(
                      'URL',
                      StudioStrings.de('URL'),
                      'العنوان',
                    ),
                    StudioLinkKind.file => t(
                      'Path',
                      StudioStrings.de('Path'),
                      'المسار',
                    ),
                    StudioLinkKind.bookmark => t(
                      'Bookmark / heading',
                      StudioStrings.de('Bookmark / heading'),
                      'إشارة مرجعية / عنوان',
                    ),
                  },
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('Cancel', StudioStrings.de('Cancel'), 'إلغاء')),
        ),
        ValueListenableBuilder(
          valueListenable: _target,
          builder: (_, target, _) => FilledButton(
            key: const ValueKey('studio-link-insert'),
            onPressed: target.text.trim().isEmpty ? null : _insert,
            child: Text(t('Insert', StudioStrings.de('Insert'), 'إدراج')),
          ),
        ),
      ],
    );
  }
}
