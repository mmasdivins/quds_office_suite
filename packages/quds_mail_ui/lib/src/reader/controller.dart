import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:quds_mail_core/quds_mail_core.dart';

import 'labels.dart';
import 'presentation.dart';

enum MailReaderMode { full, preview }

enum MailReaderContentMode { plain, html, rtf }

/// Decoded-message operations shared by compact and full reader hosts.
///
/// Only rendering state is mutable. Source and attachment snapshots retain their
/// original ownership. This controller has no account, database or network port.
final class MailReaderController extends ChangeNotifier {
  MailReaderController({
    required this._result,
    this.mode = MailReaderMode.full,
    MailReadBudget? budget,
    bool preferHtml = true,
    this._includeHeaders = true,
    this.labels = const MailReaderLabels(),
  }) : budget =
           budget ??
           (mode == MailReaderMode.preview
               ? const MailReadBudget.preview()
               : const MailReadBudget()),
       _requestedContent = preferHtml ? MailReaderContentMode.html : null {
    _presentation = _buildPresentation();
  }

  factory MailReaderController.fromBytes(
    Uint8List bytes, {
    required MailCodec codec,
    MailReaderMode mode = MailReaderMode.full,
    MailReadBudget? budget,
    bool preferHtml = true,
    bool includeHeaders = true,
    MailReaderLabels labels = const MailReaderLabels(),
  }) {
    final limits =
        budget ??
        (mode == MailReaderMode.preview
            ? const MailReadBudget.preview()
            : const MailReadBudget());
    limits.validate();
    return MailReaderController(
      result: codec.parse(bytes, budget: limits),
      mode: mode,
      budget: limits,
      preferHtml: preferHtml,
      includeHeaders: includeHeaders,
      labels: labels,
    );
  }

  final MailReaderMode mode;
  final MailReadBudget budget;

  /// Header labels and formatting of the decoded text and the view.
  final MailReaderLabels labels;
  MailParseResult _result;
  late MailReaderPresentation _presentation;
  MailReaderContentMode? _requestedContent;
  bool _includeHeaders;
  bool _disposed = false;
  int _revision = 0;
  TextSelection _selection = const TextSelection.collapsed(offset: 0);
  List<TextRange> _matches = const [];
  List<int> _attachmentMatches = const [];
  int? _selectedAttachment;
  String _query = '';
  bool _caseSensitive = false;
  bool _moreMatches = false;
  int _activeMatch = -1;
  final Map<String, MailInlineImage> _externalImages = {};
  Map<Uri, MailRemoteImageFailure> _remoteImageFailures = const {};
  Map<Uri, MailRemoteImageFailure> get remoteImageFailures =>
      _remoteImageFailures;

  MailParseResult get result => _result;
  MailReaderPresentation get presentation => _presentation;
  String get decodedText => _presentation.text;
  TextSelection get selection => _selection;
  List<TextRange> get searchMatches => _matches;
  List<int> get attachmentSearchMatches => _attachmentMatches;
  int get searchMatchCount => _matches.length + _attachmentMatches.length;
  int? get activeSearchAttachment => _selectedAttachment;
  String get searchQuery => _query;
  bool get searchHasMore => _moreMatches;
  int get activeSearchMatch => _activeMatch;
  bool get preferHtml => contentMode == MailReaderContentMode.html;
  List<MailReaderContentMode> get availableContentModes {
    final body = _result.message?.body;
    return [
      MailReaderContentMode.plain,
      if (body?.html != null &&
          (body!.rtfHtml != body.html || body.htmlPartPath != body.rtfPartPath))
        MailReaderContentMode.html,
      if (body?.rtfHtml != null) MailReaderContentMode.rtf,
    ];
  }

  MailReaderContentMode get contentMode {
    final available = availableContentModes;
    final requested = _requestedContent;
    if (requested != null && available.contains(requested)) return requested;
    // Prefer a supplied plain-text alternative by default. HTML-only mail
    // still opens in HTML unless the user explicitly chooses Plain text.
    if (requested == null && _result.message?.body.plainText != null) {
      return MailReaderContentMode.plain;
    }
    if (available.contains(MailReaderContentMode.html)) {
      return MailReaderContentMode.html;
    }
    return available.last;
  }

  MailReaderPresentation _buildPresentation({
    Iterable<MailInlineImage>? images,
  }) {
    final mode = contentMode;
    return buildMailPresentation(
      _result,
      budget: budget,
      preferHtml: mode == MailReaderContentMode.html,
      preferRtf: mode == MailReaderContentMode.rtf,
      includeHeaders: _includeHeaders,
      includeAttachmentSummary: false,
      externalImagePlaceholders: mode == MailReaderContentMode.html,
      labels: labels,
      externalImages: mode == MailReaderContentMode.html
          ? images ?? _externalImages.values
          : const [],
    );
  }

  bool get isDisposed => _disposed;
  int get revision => _revision;
  String get selectedText {
    final attachment = _selectedAttachment;
    if (attachment != null) {
      return _result.message!.attachments[attachment].displayName;
    }
    return _selection.textInside(decodedText);
  }

  /// Replace the entire saved-message identity and invalidate pending UI actions.
  void replaceResult(MailParseResult value) {
    if (_disposed) return;
    _result = value;
    _externalImages.clear();
    _remoteImageFailures = const {};
    _revision++;
    _presentation = _buildPresentation();
    _selection = const TextSelection.collapsed(offset: 0);
    _runSearch();
    notifyListeners();
  }

  void setPreferHtml(bool value) => setContentMode(
    value ? MailReaderContentMode.html : MailReaderContentMode.plain,
  );

  void setContentMode(MailReaderContentMode value) {
    if (_disposed || _requestedContent == value) return;
    _requestedContent = value;
    _revision++;
    _presentation = _buildPresentation();
    _selection = const TextSelection.collapsed(offset: 0);
    _runSearch();
    notifyListeners();
  }

  /// Admits images loaded by an explicit host action for the current message.
  /// Only URLs exposed by the inert projection are accepted. Pixel dimensions
  /// are checked from the bytes, and the cumulative reader limits still apply.
  /// [expectedResult] prevents a late host completion attaching to a replacement.
  /// Returns the number of newly admitted images. An unsupported image keeps
  /// its placeholder; a batch admitting nothing leaves view state unchanged.
  int addImages(
    Iterable<MailInlineImage> extra, {
    MailParseResult? expectedResult,
  }) {
    if (_disposed ||
        _presentation.rejected ||
        expectedResult != null && !identical(expectedResult, _result)) {
      return 0;
    }
    final candidates = Map<String, MailInlineImage>.of(_externalImages);
    for (final image in extra.take(8)) {
      final path = image.attachment.partPath;
      if (!path.startsWith('remote:')) continue;
      final uri = Uri.tryParse(path.substring(7));
      if (uri == null || !_presentation.remoteImageUrls.contains(uri)) continue;
      if (candidates.length >= 8 && !candidates.containsKey(path)) continue;
      candidates[path] = image;
    }
    if (candidates.length == _externalImages.length &&
        candidates.entries.every(
          (entry) => identical(entry.value, _externalImages[entry.key]),
        )) {
      return 0;
    }
    final rebuilt = _buildPresentation(images: candidates.values);
    if (rebuilt.rejected) return 0;
    final admitted = {
      for (final image in rebuilt.images)
        if (image.attachment.partPath.startsWith('remote:'))
          image.attachment.partPath: image,
    };
    final count = admitted.keys
        .where((path) => !_externalImages.containsKey(path))
        .length;
    if (count == 0) return 0;
    _presentation = rebuilt;
    _externalImages
      ..clear()
      ..addAll(admitted);
    _selection = const TextSelection.collapsed(offset: 0);
    _runSearch();
    _revision++;
    notifyListeners();
    return count;
  }

  /// Keep failures only for the current message's authorized placeholders.
  /// The same URL can appear more than once in the message.
  void reportRemoteImageFailures(
    Map<Uri, MailRemoteImageFailure> failures, {
    required MailParseResult expectedResult,
  }) {
    if (_disposed || !identical(expectedResult, _result)) return;
    final remaining = _presentation.remoteImageUrls;
    final updated = {
      for (final entry in _remoteImageFailures.entries)
        if (remaining.contains(entry.key)) entry.key: entry.value,
      for (final entry in failures.entries)
        if (remaining.contains(entry.key)) entry.key: entry.value,
    };
    if (mapEquals(_remoteImageFailures, updated)) return;
    _remoteImageFailures = Map.unmodifiable(updated);
    notifyListeners();
  }

  /// Offsets use UTF-16 like Flutter. Selection snaps to grapheme boundaries.
  void select(TextSelection value) {
    if (_disposed) return;
    final start = value.start.clamp(0, decodedText.length);
    final end = value.end.clamp(0, decodedText.length);
    var offset = 0, snappedStart = 0, snappedEnd = 0;
    for (final grapheme in decodedText.characters) {
      final next = offset + grapheme.length;
      if (offset <= start) snappedStart = offset;
      if (next <= end) snappedEnd = next;
      if (offset < end && next > end) snappedEnd = next;
      offset = next;
      if (offset > end) break;
    }
    if (start == decodedText.length) snappedStart = start;
    if (value.isCollapsed) snappedEnd = snappedStart;
    final selection = TextSelection(
      baseOffset: value.baseOffset <= value.extentOffset
          ? snappedStart
          : snappedEnd,
      extentOffset: value.baseOffset <= value.extentOffset
          ? snappedEnd
          : snappedStart,
    );
    if (selection == _selection && _selectedAttachment == null) return;
    _selectedAttachment = null;
    _selection = selection;
    notifyListeners();
  }

  void selectAll() =>
      select(TextSelection(baseOffset: 0, extentOffset: decodedText.length));

  void selectWordAt(int offset) {
    if (_disposed || decodedText.isEmpty) return;
    final bounded = offset.clamp(0, decodedText.length - 1);
    var start = bounded, end = bounded;
    bool whitespace(int i) => RegExp(r'\s').hasMatch(decodedText[i]);
    while (start > 0 && !whitespace(start - 1)) {
      start--;
    }
    while (end < decodedText.length && !whitespace(end)) {
      end++;
    }
    select(TextSelection(baseOffset: start, extentOffset: end));
  }

  /// Searches the displayed decoded projection and visible attachment names.
  /// Up to 1,000 matches are retained. [searchHasMore] reports the explicit cap.
  void search(String query, {bool caseSensitive = false}) {
    if (_disposed) return;
    if (query.length > 2048) {
      throw ArgumentError('Search text exceeds 2048 code units.');
    }
    _query = query;
    _caseSensitive = caseSensitive;
    _runSearch();
    notifyListeners();
  }

  void _runSearch() {
    _activeMatch = -1;
    _selectedAttachment = null;
    _moreMatches = false;
    if (_query.isEmpty) {
      _matches = const [];
      _attachmentMatches = const [];
      return;
    }
    final expression = RegExp(
      RegExp.escape(_query),
      caseSensitive: _caseSensitive,
      unicode: true,
    );
    final matches = <TextRange>[];
    for (final match in expression.allMatches(decodedText)) {
      if (matches.length == 1000) {
        _moreMatches = true;
        break;
      }
      matches.add(TextRange(start: match.start, end: match.end));
    }
    final attachments = <int>[];
    final message = _result.message;
    if (!_presentation.rejected && message != null) {
      for (final (index, attachment) in message.attachments.indexed) {
        if (!expression.hasMatch(attachment.displayName)) continue;
        if (matches.length + attachments.length == 1000) {
          _moreMatches = true;
          break;
        }
        attachments.add(index);
      }
    }
    _matches = List.unmodifiable(matches);
    _attachmentMatches = List.unmodifiable(attachments);
  }

  /// Advances to a match. Only a text match has an offset in [decodedText];
  /// a filename match instead sets [activeSearchAttachment].
  TextRange? nextSearchMatch({bool backwards = false}) {
    final count = searchMatchCount;
    if (_disposed || count == 0) return null;
    _activeMatch = backwards
        ? (_activeMatch <= 0 ? count - 1 : _activeMatch - 1)
        : (_activeMatch + 1) % count;
    if (_activeMatch >= _matches.length) {
      _selectedAttachment = _attachmentMatches[_activeMatch - _matches.length];
      _selection = const TextSelection.collapsed(offset: 0);
      notifyListeners();
      return null;
    }
    final range = _matches[_activeMatch];
    select(TextSelection(baseOffset: range.start, extentOffset: range.end));
    // select may be unchanged, but the current result indicator still changes.
    notifyListeners();
    return range;
  }

  @override
  void dispose() {
    _disposed = true;
    _revision++;
    super.dispose();
  }
}
