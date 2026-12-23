import 'package:quds_office_editor/quds_office_editor.dart';
import 'package:quds_office_engine/quds_office_automation.dart';

import 'studio_assistant_client.dart';
import 'studio_assistant_document.dart';
import 'studio_document_assistant_prompt.dart';

typedef _TextSpan = ({int paragraph, int run, int start, int end, String text});

/// A bounded list of literal text spans from the request's shared scope.
/// The model can replace their text, while Studio owns all edit coordinates.
final class StudioFormattedText {
  StudioFormattedText._(this._spans);

  static const maxSpans = 48;
  final List<_TextSpan> _spans;

  static StudioFormattedText? capture(StudioAssistantDocument document) {
    final context = document.context;
    final selected = context.scope == DocAssistantScope.selection
        ? context.selection
        : null;
    if (!document.canInsert ||
        !document.controller.canApplyAutomationDocument ||
        context.scope == DocAssistantScope.none ||
        context.truncated ||
        (context.scope == DocAssistantScope.selection &&
            (selected == null ||
                selected.isCollapsed ||
                context.selectionTruncated))) {
      return null;
    }

    final paragraphs = document.controller.document.paragraphs.toList();
    final spans = <_TextSpan>[];
    final textParts = RegExp(r'[^\r\n\t\x00-\x1f\uFFFC]+');
    for (
      var index = selected?.startParagraph ?? 0;
      index <= (selected?.endParagraph ?? paragraphs.length - 1);
      index++
    ) {
      final paragraph = paragraphs[index];
      // Complex fields and protected wrappers can cover more than one run.
      if (paragraph.inlines.any(
        (inline) =>
            inline is WmlFieldBoundary || inline is WmlContentControlBoundary,
      )) {
        continue;
      }
      final start = selected?.startParagraph == index
          ? selected!.startOffset
          : 0;
      final end = selected?.endParagraph == index
          ? selected!.endOffset
          : paragraph.text.length;
      var offset = 0;
      for (final (run, inline)
          in paragraph.inlines.whereType<WmlRun>().indexed) {
        if (inline.paragraphAnchoredPicture != null) continue;
        final next = offset + inline.text.length;
        if (!inline.isAtomic && offset < end && next > start) {
          final from = start.clamp(offset, next);
          final to = end.clamp(offset, next);
          for (final part in textParts.allMatches(
            inline.text.substring(from - offset, to - offset),
          )) {
            final raw = part[0]!;
            if (raw.trim().isEmpty) continue;
            final text = raw.trim();
            final first =
                from + part.start + raw.length - raw.trimLeft().length;
            spans.add((
              paragraph: index,
              run: run,
              start: first - offset,
              end: first - offset + text.length,
              text: text,
            ));
            if (spans.length > 2000) return null;
          }
        }
        offset = next;
      }
    }
    return spans.isEmpty ? null : StudioFormattedText._(spans);
  }

  Map<String, Object?> toInferenceJson({int offset = 0}) => {
    'total': _spans.length,
    if (offset + maxSpans < _spans.length) 'nextOffset': offset + maxSpans,
    'spans': [
      for (final (id, span) in _spans.indexed.skip(offset).take(maxSpans))
        {
          'id': id,
          'paragraph': span.paragraph,
          'run': span.run,
          'text': span.text,
        },
    ],
  };

  StudioDocumentPlan proposal(Map<String, Object?> arguments) {
    const invalid = AssistantException(
      AssistantErrorCode.invalidResponse,
      'Use replacements with a unique id from formattedText and one literal line of text per id.',
    );
    final changes = arguments['replacements'];
    if (arguments.length != 1 ||
        changes is! List<Object?> ||
        changes.isEmpty ||
        changes.length > maxSpans) {
      throw invalid;
    }
    final textById = <int, String>{};
    var length = 0;
    final controls = RegExp(r'[\x00-\x1f\uFFFC]');
    for (final change in changes) {
      if (change is! Map<String, Object?> ||
          change.keys.any(
            (key) => key != 'id' && key != 'text' && key != 'find',
          )) {
        throw invalid;
      }
      final id = change['id'];
      final text = change['text'];
      final find = change['find'];
      if (id is! int ||
          id < 0 ||
          id >= _spans.length ||
          text is! String ||
          text.trim().isEmpty ||
          controls.hasMatch(text) ||
          textById.containsKey(id)) {
        throw invalid;
      }
      final source = _spans[id].text;
      if (find != null &&
          (find is! String || find.isEmpty || find.length > source.length)) {
        throw invalid;
      }
      final literal = find as String?;
      final replacement = literal == null ? text.trim() : text;
      final count = literal?.allMatches(source).length ?? 1;
      if (count == 0) throw invalid;
      length += literal == null
          ? replacement.length
          : source.length + count * (replacement.length - literal.length);
      if (length > docAssistantOutputChars) throw invalid;
      textById[id] = literal == null
          ? replacement
          : source.replaceAll(literal, replacement);
    }
    // Work back to front so a length change never invalidates another span.
    final steps = [
      for (var id = _spans.length - 1; id >= 0; id--)
        if (textById[id] case final text? when text != _spans[id].text)
          OfficeMacroStep(
            tool: 'docx.replaceRunText',
            arguments: {
              'paragraph': _spans[id].paragraph,
              'run': _spans[id].run,
              'expectText': _spans[id].text,
              'start': _spans[id].start,
              'end': _spans[id].end,
              'text': text,
            },
          ),
    ];
    if (steps.isEmpty) throw invalid;
    return StudioDocumentPlan(
      OfficeMacro(
        name: 'Update formatted text',
        format: OfficeMacroFormat.docx,
        steps: steps,
      ),
      const {},
    );
  }
}
