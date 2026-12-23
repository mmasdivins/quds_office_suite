import 'package:quds_office_editor/quds_office_editor.dart';

import 'studio_assistant_document.dart';

/// Inspect the shared portion of a paragraph using native UTF-16 offsets.
Map<String, Object?> studioDocumentFormatting(
  StudioAssistantDocument document,
  Map<String, Object?> arguments,
) {
  const invalid = {
    'error': 'Choose a paragraph and start offset within the shared text.',
  };
  final index = arguments['paragraph'];
  final requestedOffset = arguments['start'];
  if (index is! int ||
      (requestedOffset != null && requestedOffset is! int) ||
      arguments.keys.any((key) => key != 'paragraph' && key != 'start')) {
    return invalid;
  }
  final context = document.context;
  final selection = context.scope == DocAssistantScope.selection
      ? context.selection
      : null;
  if (context.truncated ||
      context.scope == DocAssistantScope.none ||
      (context.scope == DocAssistantScope.selection &&
          (selection == null ||
              selection.isCollapsed ||
              context.selectionTruncated)) ||
      (selection != null &&
          (index < selection.startParagraph ||
              index > selection.endParagraph))) {
    return invalid;
  }
  final paragraphs = document.controller.document.paragraphs;
  if (index < 0 || index >= paragraphs.length) return invalid;
  final paragraph = paragraphs.elementAt(index);
  final first = selection?.startParagraph == index ? selection!.startOffset : 0;
  final end = selection?.endParagraph == index
      ? selection!.endOffset
      : paragraph.text.length;
  return _formatParagraph(
    paragraph,
    index,
    requestedOffset as int? ?? first,
    first,
    end,
  );
}

Map<String, Object?> _formatParagraph(
  WmlParagraph paragraph,
  int index,
  int start,
  int first,
  int end,
) {
  const invalid = {'error': 'Choose an offset within the shared paragraph.'};
  final text = paragraph.text;
  bool splitsSurrogate(int offset) =>
      offset > 0 &&
      offset < text.length &&
      text.codeUnitAt(offset) >= 0xDC00 &&
      text.codeUnitAt(offset) <= 0xDFFF;
  if (start < first || start > end || splitsSurrogate(start)) return invalid;
  var windowEnd = (start + 1200).clamp(start, end);
  if (splitsSurrogate(windowEnd)) windowEnd--;
  final runs = <Map<String, Object?>>[];
  var offset = 0;
  var nextOffset = windowEnd;
  for (final (runIndex, run) in paragraph.inlines.whereType<WmlRun>().indexed) {
    if (run.paragraphAnchoredPicture != null) continue;
    final next = offset + run.text.length;
    if (next > start && offset < windowEnd) {
      final from = offset.clamp(start, windowEnd);
      if (runs.length == 20) {
        nextOffset = from;
        break;
      }
      final to = next.clamp(start, windowEnd);
      final props = run.properties;
      runs.add({
        'run': runIndex,
        'start': from,
        'end': to,
        'runStart': from - offset,
        'runEnd': to - offset,
        'runLength': run.text.length,
        'note': ?run.noteRefId,
        if (run.noteRefId != null) 'endnote': run.noteRefEndnote,
        if (run.commentIds.isNotEmpty) 'comments': run.commentIds,
        if (run.fieldInstruction != null) 'fieldResult': true,
        'text': text.substring(from, to),
        'characterStyle': ?props.styleId,
        'bold': props.bold,
        'italic': props.italic,
        'underline': props.underline.name,
        'strike': props.strike,
        'allCaps': props.allCaps,
        'smallCaps': props.smallCaps,
        'color': props.color,
        'highlight': ?props.highlight,
        'size': props.fontSizePoints,
        'font': props.asciiFont,
        'csFont': props.csFont,
        'verticalAlignment': props.vertAlign.name,
        'language': ?props.proofingLanguage,
        if (run.hyperlink != null) 'hasLink': true,
        if (run.isAtomic) 'atomic': true,
      });
    }
    offset = next;
  }
  final props = paragraph.properties;
  return {
    'paragraph': index,
    'start': start,
    'end': nextOffset,
    'text': text.substring(start, nextOffset),
    if (nextOffset < end) 'nextStart': nextOffset,
    'style': props.styleId ?? 'Normal',
    'headingLevel': ?props.headingLevel,
    'alignment': props.justification.name,
    'spacingBefore': props.spacingBefore,
    'spacingAfter': props.spacingAfter,
    'lineSpacing': props.lineSpacing,
    'lineSpacingRule': props.lineSpacingRule.name,
    'indent': {
      'left': props.indent.left,
      'right': props.indent.right,
      'firstLine': props.indent.firstLine,
      'hanging': props.indent.hanging,
    },
    'listId': ?props.numId,
    if (props.numId != null) 'listLevel': props.ilvl,
    'keepWithNext': props.keepWithNext,
    'pageBreakBefore': props.pageBreakBefore,
    'runs': runs,
  };
}

Map<String, Object?> studioDocumentStyles(
  WmlDocument document,
  Map<String, Object?> arguments,
) {
  final offset = arguments['offset'] ?? 0;
  if (offset is! int ||
      offset < 0 ||
      arguments.keys.any((key) => key != 'offset')) {
    return {'error': 'Use a nonnegative style list offset.'};
  }
  final native = WordDeserializer().nativeStyles(document);
  final styles = <String, Map<String, Object?>>{
    for (final style in native)
      style.id: {
        'id': style.id,
        'name': style.name,
        'type': style.type,
        'basedOn': ?style.basedOn,
      },
  };
  for (final style in [...WordStyles.catalog, ...document.styles]) {
    if (styles[style.id] case {
      'type': final String type,
    } when type != 'paragraph') {
      continue;
    }
    styles[style.id] = {
      'id': style.id,
      'name': style.name,
      'type': 'paragraph',
      'basedOn': ?style.basedOn,
      'headingLevel': ?style.headingLevel,
      'alignment': style.justification.name,
      'size': style.fontSizePoints,
      'bold': style.bold,
      'italic': style.italic,
      'color': style.color,
      'font': ?style.font,
    };
  }
  final end = offset + 24;
  return {
    'total': styles.length,
    'styles': styles.values.skip(offset).take(24).toList(),
    if (end < styles.length) 'nextOffset': end,
  };
}

typedef StudioDocumentPart = ({
  Map<String, Object?> selector,
  Iterable<WmlParagraph> paragraphs,
});

Iterable<StudioDocumentPart> studioDocumentParts(WmlDocument document) sync* {
  yield (selector: const {'story': 'body'}, paragraphs: document.paragraphs);
  for (final (index, section) in document.sections.indexed) {
    final stories = {
      'header': section.header,
      'footer': section.footer,
      'firstHeader': section.firstHeader,
      'firstFooter': section.firstFooter,
      'evenHeader': section.evenHeader,
      'evenFooter': section.evenFooter,
    };
    for (final entry in stories.entries) {
      if (entry.value.isEmpty ||
          section.preservedStories.containsKey(entry.key)) {
        continue;
      }
      yield (
        selector: {'story': entry.key, 'section': index},
        paragraphs: entry.value,
      );
    }
  }
  for (final (story, notes) in [
    ('footnote', document.footnotes),
    ('endnote', document.endnotes),
  ]) {
    for (final note in notes) {
      if (note.id <= 0) continue;
      yield (
        selector: {'story': story, 'note': note.id},
        paragraphs: note.allParagraphs,
      );
    }
  }
  for (final comment in document.comments) {
    yield (
      selector: {'story': 'comment', 'comment': comment.id},
      paragraphs: comment.paragraphs,
    );
  }
}

Map<String, Object?> studioListDocumentParts(
  WmlDocument document,
  Map<String, Object?> arguments,
) {
  final offset = arguments['offset'] ?? 0;
  if (offset is! int ||
      offset < 0 ||
      arguments.keys.any((key) => key != 'offset')) {
    return {'error': 'Use a nonnegative part list offset.'};
  }
  final parts = studioDocumentParts(document).skip(offset).take(25).toList();
  return {
    'parts': [
      for (final (index, part) in parts.take(24).indexed)
        {
          'part': offset + index,
          ...part.selector,
          'paragraphCount': part.paragraphs.length,
        },
    ],
    if (parts.length > 24) 'nextOffset': offset + 24,
  };
}

Map<String, Object?> studioReadDocumentPart(
  WmlDocument document,
  Map<String, Object?> arguments,
) {
  const invalid = {
    'error': 'Use a listed part and valid paragraph index and offset.',
  };
  final id = arguments['part'];
  final index = arguments['paragraph'];
  final start = arguments['start'] ?? 0;
  final sourceRun = arguments['sourceRun'];
  if (id is! int ||
      id < 0 ||
      index is! int ||
      index < 0 ||
      start is! int ||
      start < 0 ||
      (sourceRun != null && (sourceRun is! int || sourceRun < 0)) ||
      arguments.keys.any(
        (key) =>
            !const {'part', 'paragraph', 'start', 'sourceRun'}.contains(key),
      )) {
    return invalid;
  }
  final part = studioDocumentParts(document).skip(id).firstOrNull;
  final paragraph = part?.paragraphs.skip(index).firstOrNull;
  if (part == null || paragraph == null) return invalid;
  if (sourceRun is int) {
    final run = paragraph.inlines
        .whereType<WmlRun>()
        .skip(sourceRun)
        .firstOrNull;
    if (run == null) return {'error': 'Choose an existing native run index.'};
    final pPr = paragraph.properties.sourcePropertiesXml;
    final rPr = run.properties.sourcePropertiesXml;
    return {
      'part': id,
      ...part.selector,
      'paragraph': index,
      'run': sourceRun,
      if (pPr != null && pPr.length <= 4096) 'sourceParagraphProperties': pPr,
      if (rPr != null && rPr.length <= 4096) 'sourceRunProperties': rPr,
      if ((pPr?.length ?? 0) > 4096 || (rPr?.length ?? 0) > 4096)
        'sourcePropertiesTooLarge': true,
    };
  }
  return {
    'part': id,
    ...part.selector,
    ..._formatParagraph(paragraph, index, start, 0, paragraph.text.length),
  };
}

/// Inspect native citation fields and their visible results without sending
/// library credentials, item URIs, raw field instructions, or item metadata.
Map<String, Object?> studioDocumentCitations(
  WmlDocument document,
  Map<String, Object?> arguments, {
  required bool includeParts,
}) {
  final offset = arguments['offset'] ?? 0;
  if (offset is! int ||
      offset < 0 ||
      arguments.keys.any((key) => key != 'offset')) {
    return {'error': 'Use a nonnegative citation list offset.'};
  }
  final locations = <WmlParagraph, Map<String, Object?>>{
    for (final part in studioDocumentParts(document))
      if (includeParts || part.selector['story'] == 'body')
        for (final (index, paragraph) in part.paragraphs.indexed)
          paragraph: {...part.selector, 'paragraph': index},
  };
  final matches = <Map<String, Object?>>[];
  final counts = <ZoteroFieldKind, int>{};
  var sharedIndex = 0;
  var hasNext = false;
  for (final field in WordZotero.fields(document)) {
    final index = counts.update(
      field.kind,
      (value) => value + 1,
      ifAbsent: () => 0,
    );
    final location = locations[field.paragraph];
    if (location == null || !field.paragraphs.every(locations.containsKey)) {
      continue;
    }
    if (sharedIndex++ < offset) continue;
    if (matches.length == 16) {
      hasNext = true;
      break;
    }
    matches.add({
      ...location,
      'kind': field.kind.name,
      'index': index,
      'start': field.start,
      'end': field.end,
      'endParagraph': locations[field.paragraphs.last]?['paragraph'],
      'text': String.fromCharCodes(field.cachedText.runes.take(400)),
      'valid': field.isValid,
      'editable': field.canEdit,
      'paragraphCount': field.paragraphs.length,
    });
  }
  return {
    'fields': matches,
    if (hasNext) 'nextOffset': offset + matches.length,
  };
}
