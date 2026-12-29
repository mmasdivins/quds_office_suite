import 'dart:async';
import 'dart:math';

import 'package:crisp_marker/crisp_marker.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:quds_office_editor/quds_office_editor.dart';

import 'studio_marker_store_io.dart'
    if (dart.library.js_interop) 'studio_marker_store_web.dart';
import 'studio_web_data_store.dart';

/// A download or a run that the user ended.
final class StudioMarkerCancelled implements Exception {
  const StudioMarkerCancelled();
}

/// The models that add vowel signs and points. Each is downloaded only when
/// the user asks for it, and checked against its pinned length and hash every
/// time it is read. Texts stay on this device.
class StudioMarkerModels extends ChangeNotifier {
  StudioMarkerModels({
    StudioWebDataStore? store,
    this._client = http.Client.new,
    this.models = markerModels,
    int? workers,
  }) : _store = store ?? createStudioMarkerStore(),
       _workers = workers ?? studioMarkerWorkers;

  final StudioWebDataStore _store;
  final http.Client Function() _client;
  final List<MarkerModel> models;

  /// How many isolates work at once; 0 stays on this one.
  final int _workers;

  final _installed = <String>{};

  /// Downloads that the device had no room to keep, for this session.
  final _loose = <String, Uint8List>{};
  http.Client? _running;
  bool _cancelled = false;

  bool installed(MarkerModel model) => _installed.contains(model.id);
  bool get busy => _running != null;

  Future<void>? _refreshing;

  /// Looks which models are there.
  Future<void> refresh() => _refreshing ??= () async {
    for (final model in models) {
      if (await _read(model) != null) _installed.add(model.id);
    }
    notifyListeners();
  }().whenComplete(() => _refreshing = null);

  /// The file of [model] if it is there and as published.
  Future<Uint8List?> _read(MarkerModel model) async {
    final bytes = _loose[model.id] ?? await _store.read(model.id);
    if (bytes == null) return null;
    return await _asPublished(model, bytes) ? bytes : null;
  }

  static Future<bool> _asPublished(MarkerModel model, Uint8List bytes) async =>
      bytes.length == model.bytes &&
      await compute(_digest, bytes) == model.sha256;

  static String _digest(Uint8List bytes) => sha256.convert(bytes).toString();

  Future<void> install(
    MarkerModel model,
    void Function(int received, int total) progress,
  ) async {
    if (busy) throw StateError('Another download is running');
    _cancelled = false;
    final client = _running = _client();
    notifyListeners();
    try {
      final response = await client
          .send(http.Request('GET', Uri.parse(model.source)))
          .timeout(const Duration(seconds: 45));
      if (response.statusCode != 200) {
        throw StateError('HTTP ${response.statusCode}');
      }
      final bytes = Uint8List(model.bytes);
      var received = 0;
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 45),
      )) {
        if (_cancelled) throw const StudioMarkerCancelled();
        if (chunk.length > bytes.length - received) {
          throw StateError('The file is not the published one');
        }
        bytes.setAll(received, chunk);
        progress(received += chunk.length, bytes.length);
      }
      if (_cancelled) throw const StudioMarkerCancelled();
      if (received != bytes.length || !await _asPublished(model, bytes)) {
        throw StateError('The file is not the published one');
      }
      if (!await _store.write(model.id, bytes)) _loose[model.id] = bytes;
      _installed.add(model.id);
    } on Object {
      // Closing the client ends the transfer with an error of its own.
      if (_cancelled) throw const StudioMarkerCancelled();
      rethrow;
    } finally {
      client.close();
      _running = null;
      notifyListeners();
    }
  }

  /// Ends the running download.
  void cancel() {
    _cancelled = true;
    _running?.close();
  }

  Future<void> remove(MarkerModel model) async {
    _loose.remove(model.id);
    await _store.delete(model.id);
    _installed.remove(model.id);
    notifyListeners();
  }

  /// The changes that add marks to each of [texts], within its range.
  /// [progress] gets the share that is done, and [onDoubt] the words that the
  /// model is not sure about, in the order in which they are found.
  Future<List<List<OfficeTextChange>>> changes(
    MarkerModel model,
    List<String> texts,
    List<({int start, int end})> ranges, {
    void Function(double share)? progress,
    void Function(int text, MarkedWord word)? onDoubt,
    bool Function()? cancelled,
  }) async {
    final file = await _read(model);
    if (file == null) {
      _installed.remove(model.id);
      notifyListeners();
      throw StateError('The model is missing or damaged');
    }
    void check() {
      if (cancelled?.call() ?? false) throw const StudioMarkerCancelled();
    }

    final out = List.filled(texts.length, const <OfficeTextChange>[]);
    final total = max(1, texts.fold(0, (sum, text) => sum + text.length));
    var done = 0;
    if (_workers == 0) {
      final marker = Marker.read(file);
      for (final [first, last] in _portions(texts, 2000)) {
        final steps = marker.steps(
          texts.sublist(first, last),
          ranges: ranges.sublist(first, last),
          onWord: (i, word) {
            if (word.isDoubtful) onDoubt?.call(first + i, word);
          },
        );
        for (final marked in steps) {
          if (marked != null) out.setAll(first, _asOffice(marked));
          // The page draws and hears the button in between.
          await Future<void>.delayed(Duration.zero);
          check();
        }
        for (final text in texts.sublist(first, last)) {
          done += text.length;
        }
        progress?.call(done / total);
      }
      return out;
    }

    // An isolate needs a moment for the model, so that each gets enough to do.
    final portions = _portions(texts, max(4000, total ~/ (_workers * 8)));
    var next = 0;
    Future<void> work() async {
      while (next < portions.length) {
        check();
        final [first, last] = portions[next++];
        final part = texts.sublist(first, last);
        final (marked, doubts) = await compute(_mark, (
          model: file,
          texts: part,
          ranges: ranges.sublist(first, last),
        ));
        out.setAll(first, marked);
        for (final (i, word) in doubts) {
          onDoubt?.call(first + i, word);
        }
        for (final text in part) {
          done += text.length;
        }
        progress?.call(done / total);
      }
    }

    await Future.wait([for (var i = 0; i < _workers; i++) work()]);
    check();
    return out;
  }

  static (List<List<OfficeTextChange>>, List<(int, MarkedWord)>) _mark(
    ({Uint8List model, List<String> texts, List<({int start, int end})> ranges})
    job,
  ) {
    final doubts = <(int, MarkedWord)>[];
    final steps = Marker.read(job.model).steps(
      job.texts,
      ranges: job.ranges,
      onWord: (i, word) {
        if (word.isDoubtful) doubts.add((i, word));
      },
    );
    return (_asOffice(steps.last!), doubts);
  }

  static List<List<OfficeTextChange>> _asOffice(
    List<List<TextChange>> changes,
  ) => [
    for (final list in changes)
      [for (final c in list) (start: c.start, end: c.end, text: c.text)],
  ];

  /// Neighbouring texts of at least [size] letters together.
  static List<List<int>> _portions(List<String> texts, int size) {
    final out = <List<int>>[];
    var first = 0, letters = 0;
    for (final (i, text) in texts.indexed) {
      letters += text.length;
      if (letters >= size || i + 1 == texts.length) {
        out.add([first, i + 1]);
        first = i + 1;
        letters = 0;
      }
    }
    return out;
  }
}

/// Shared by the menu and the overview of downloads.
final studioMarkerModels = StudioMarkerModels();
