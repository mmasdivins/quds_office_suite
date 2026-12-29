import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quds_mail_core/quds_mail_core.dart';
import 'package:quds_mail_store/quds_mail_store.dart';
import 'package:quds_office_engine/quds_office_engine.dart' show OfficeFind;

import 'studio_mail_recipients.dart';

/// Builds a bounded, stable list for all recipient fields in the current draft.
List<MailAddress> studioComposeRecentAddresses(
  List<MailRecentCorrespondent> observations,
  String sender,
) {
  final own = sender.toLowerCase();
  final recent = <String, MailAddress>{};
  for (final entry in observations) {
    final address = entry.mailbox.address;
    if (!StudioMailRecipients.isSupportedAddress(address) ||
        address.toLowerCase() == own) {
      continue;
    }
    final key = StudioMailRecipients.identityKey(address);
    final rawName = entry.mailbox.displayName;
    final name = rawName != null && rawName.length <= 160
        ? rawName
              .replaceAll(
                RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'),
                '',
              )
              .trim()
        : '';
    if (recent.containsKey(key)) {
      if (recent[key]!.displayName == null && name.isNotEmpty) {
        recent[key] = MailAddress(address, displayName: name);
      }
    } else if (recent.length < 6000) {
      recent[key] = MailAddress(
        address,
        displayName: name.isEmpty ? null : name,
      );
    }
  }
  return List.unmodifiable(recent.values);
}

/// The editable recipient token under the caret. Commas and semicolons are
/// the same separators used by the submission parser.
final class StudioMailRecipientToken {
  const StudioMailRecipientToken._(this.start, this.end, this.query, this.used);
  final int start;
  final int end;
  final String query;
  final Set<String> used;

  static final _separator = RegExp('[,;]');

  static StudioMailRecipientToken? fromValue(TextEditingValue value) {
    final text = value.text;
    final offset = value.selection.extentOffset;
    if (!value.selection.isCollapsed ||
        offset < 0 ||
        offset > text.length ||
        text.length > StudioMailRecipients.maxInputLength ||
        (value.composing.isValid && !value.composing.isCollapsed)) {
      return null;
    }
    var start = 0;
    var end = text.length;
    final tokens = <String>[];
    for (final separator in _separator.allMatches(text)) {
      if (separator.start >= offset) {
        end = separator.start;
        break;
      }
      tokens.add(text.substring(start, separator.start));
      start = separator.end;
    }
    if (end < text.length) {
      tokens.addAll(text.substring(end + 1).split(_separator));
    }
    var first = start;
    var last = end;
    while (first < last && text[first] == ' ') {
      first++;
    }
    while (last > first && text[last - 1] == ' ') {
      last--;
    }
    final query = offset < first
        ? ''
        : text.substring(first, offset).trim().toLowerCase();
    if (query.isEmpty || query.length > 254) return null;
    return StudioMailRecipientToken._(first, last, query, {
      for (final token in tokens.map((token) => token.trim()))
        if (StudioMailRecipients.isSupportedAddress(token))
          StudioMailRecipients.identityKey(token),
    });
  }

  bool matches(MailAddress mailbox) {
    final address = mailbox.address.toLowerCase();
    return address != query &&
        !used.contains(StudioMailRecipients.identityKey(mailbox.address)) &&
        (address.contains(query) ||
            OfficeFind.contains(mailbox.displayName ?? '', query));
  }

  /// Whether the name or address has a word starting with the typed text.
  bool leads(MailAddress mailbox) =>
      RegExp('(?:^|[\\s.@_-])${RegExp.escape(query)}').hasMatch(
        '${mailbox.displayName?.toLowerCase() ?? ''} '
        '${mailbox.address.toLowerCase()}',
      );

  /// Enters [mailbox] here. The last one also gets a separator, so the next
  /// recipient can be typed right away.
  TextEditingValue replace(TextEditingValue value, String mailbox) {
    final last = value.text.substring(end).trim().isEmpty;
    final entered = last ? '$mailbox; ' : mailbox;
    return TextEditingValue(
      text: value.text.replaceRange(
        start,
        last ? value.text.length : end,
        entered,
      ),
      selection: TextSelection.collapsed(offset: start + entered.length),
    );
  }
}

/// Marks entered recipients. The address still being typed stays plain, and an
/// entered address that cannot be used is shown as an error.
class StudioMailRecipientController extends TextEditingController {
  StudioMailRecipientController({super.text});

  bool _typing = false;
  set typing(bool value) {
    if (_typing == value) return;
    _typing = value;
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (withComposing && value.isComposingRangeValid ||
        text.length > StudioMailRecipients.maxInputLength) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final colors = Theme.of(context).colorScheme;
    final spans = <InlineSpan>[];
    for (final part in RegExp(r'[,;\s]+|[^,;\s]+').allMatches(text)) {
      final word = part[0]!;
      final separator = RegExp(r'^[,;\s]').hasMatch(word);
      if (separator || _typing && part.end == text.length) {
        spans.add(TextSpan(text: word));
        continue;
      }
      final valid = StudioMailRecipients.isSupportedAddress(word);
      spans.add(
        TextSpan(
          text: word,
          style: valid
              ? TextStyle(
                  color: colors.onSecondaryContainer,
                  backgroundColor: colors.secondaryContainer,
                )
              : TextStyle(
                  color: colors.error,
                  decoration: TextDecoration.underline,
                  decorationColor: colors.error,
                ),
        ),
      );
    }
    return TextSpan(style: style, children: spans);
  }
}

/// Focus-local popup for one To, Cc, or Bcc field. The compose host shares a
/// single account lookup so moving between fields does no additional I/O.
class StudioMailRecipientField extends StatefulWidget {
  const StudioMailRecipientField({
    super.key,
    required this.controller,
    required this.decoration,
    required this.loadRecent,
    this.searchDirectory,
  });

  final TextEditingController controller;
  final InputDecoration decoration;
  final Future<List<MailAddress>> Function() loadRecent;

  /// Finds people in the organization's directory after a pause in typing.
  final Future<List<MailAddress>> Function(String query)? searchDirectory;

  @override
  State<StudioMailRecipientField> createState() =>
      _StudioMailRecipientFieldState();
}

class _StudioMailRecipientFieldState extends State<StudioMailRecipientField> {
  final _anchor = LayerLink();
  final _overlay = OverlayPortalController();
  late final _focus = FocusNode(onKeyEvent: _key);
  List<MailAddress>? _recent;
  List<MailAddress> _options = const [];
  var _highlight = 0;
  bool _loading = false;
  Timer? _directoryDelay;
  (String, List<MailAddress>)? _directory;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_refresh);
    widget.controller.addListener(_refresh);
  }

  @override
  void dispose() {
    _directoryDelay?.cancel();
    widget.controller.removeListener(_refresh);
    _focus.dispose();
    super.dispose();
  }

  void _refresh() {
    if (widget.controller case final StudioMailRecipientController recipients) {
      if (recipients._typing != _focus.hasFocus) {
        // Notifies this listener again with the current state.
        recipients.typing = _focus.hasFocus;
        return;
      }
    }
    final token = _focus.hasFocus
        ? StudioMailRecipientToken.fromValue(widget.controller.value)
        : null;
    if (_focus.hasFocus && _recent == null && !_loading) {
      unawaited(_load());
    }
    final matches = token == null ? const <MailAddress>[] : _matches(token);
    // People found later are added below; the chosen row stays chosen.
    final selected = _highlight < _options.length ? _options[_highlight] : null;
    final kept = matches.indexWhere((option) => identical(option, selected));
    _highlight = token != null && token.query == _query && kept > 0 ? kept : 0;
    _query = token?.query;
    _options = matches;
    _scheduleDirectory(token, matches.length);
    if (matches.isEmpty) {
      if (_overlay.isShowing) _overlay.hide();
    } else if (!_overlay.isShowing) {
      _overlay.show();
    }
    if (mounted) setState(() {});
  }

  String? _query;

  void _scheduleDirectory(StudioMailRecipientToken? token, int matches) {
    final search = widget.searchDirectory;
    final query = token?.query;
    if (search == null ||
        query == null ||
        query.length < 3 ||
        matches >= 8 ||
        _directory?.$1 == query) {
      _directoryDelay?.cancel();
      _directoryDelay = null;
      _pendingQuery = null;
      return;
    }
    if (_pendingQuery == query) return;
    _pendingQuery = query;
    _directoryDelay?.cancel();
    _directoryDelay = Timer(const Duration(milliseconds: 400), () async {
      var people = const <MailAddress>[];
      try {
        people = await search(query);
      } on Object {
        // Local suggestions remain.
      }
      if (!mounted || _pendingQuery != query) return;
      _directory = (query, people);
      _refresh();
    });
  }

  String? _pendingQuery;

  /// Newest correspondents first, with word starts before other matches.
  List<MailAddress> _matches(StudioMailRecipientToken token) {
    final found = (_recent ?? const <MailAddress>[])
        .where(token.matches)
        .toList();
    final known = {for (final option in found) option.address.toLowerCase()};
    return [
      ...found.where(token.leads),
      ...found.where((option) => !token.leads(option)),
      // The server also matches parts that are not shown here.
      if (_directory case (final query, final people) when query == token.query)
        for (final person in people)
          if (StudioMailRecipients.isSupportedAddress(person.address) &&
              !token.used.contains(
                StudioMailRecipients.identityKey(person.address),
              ) &&
              known.add(person.address.toLowerCase()))
            person,
    ].take(8).toList();
  }

  Future<void> _load() async {
    _loading = true;
    try {
      final rows = await widget.loadRecent();
      if (!mounted) return;
      _recent = rows;
    } on Object {
      if (!mounted) return;
      _recent = const [];
    } finally {
      _loading = false;
    }
    _refresh();
  }

  void _choose(MailAddress option) {
    final value = widget.controller.value;
    final token = StudioMailRecipientToken.fromValue(value);
    if (token == null || !_matches(token).contains(option)) return;
    widget.controller.value = token.replace(value, option.address);
    _overlay.hide();
  }

  /// Closes a complete address at the end of the field with a separator.
  bool _enterTyped() {
    final value = widget.controller.value;
    final token = StudioMailRecipientToken.fromValue(value);
    if (token == null || value.text.substring(token.end).trim().isNotEmpty) {
      return false;
    }
    final address = value.text.substring(token.start, token.end);
    if (!StudioMailRecipients.isSupportedAddress(address)) return false;
    widget.controller.value = token.replace(value, address);
    return true;
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final enter =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    final tab =
        key == LogicalKeyboardKey.tab &&
        !HardwareKeyboard.instance.isShiftPressed &&
        !HardwareKeyboard.instance.isControlPressed &&
        !HardwareKeyboard.instance.isAltPressed;
    if (!_overlay.isShowing) {
      // Without a finished address, Tab moves on to the next field.
      return (enter || tab) && _enterTyped()
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.escape) {
      _overlay.hide();
    } else if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      setState(
        () => _highlight =
            (_highlight + (key == LogicalKeyboardKey.arrowDown ? 1 : -1)).clamp(
              0,
              _options.length - 1,
            ),
      );
    } else if (enter || tab) {
      _choose(_options[_highlight]);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => OverlayPortal(
      controller: _overlay,
      overlayChildBuilder: (context) => Positioned(
        width: constraints.maxWidth,
        child: CompositedTransformFollower(
          link: _anchor,
          showWhenUnlinked: false,
          targetAnchor: Alignment.bottomLeft,
          child: TextFieldTapRegion(
            child: Material(
              elevation: 5,
              borderRadius: BorderRadius.circular(4),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (index, option) in _options.indexed)
                    Semantics(
                      selected: index == _highlight,
                      child: InkWell(
                        canRequestFocus: false,
                        onTap: () => _choose(option),
                        child: ColoredBox(
                          color: index == _highlight
                              ? Theme.of(context).colorScheme.secondaryContainer
                              : Colors.transparent,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            child: Text(
                              option.displayName == null
                                  ? option.address
                                  : '${option.displayName} · ${option.address}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      child: CompositedTransformTarget(
        link: _anchor,
        child: TextField(
          controller: widget.controller,
          focusNode: _focus,
          keyboardType: TextInputType.emailAddress,
          decoration: widget.decoration,
        ),
      ),
    ),
  );
}
