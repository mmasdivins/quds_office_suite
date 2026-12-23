import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// One open document as shown by [StudioDocumentTabs].
typedef StudioDocumentTab = ({
  Object id,
  String name,
  String? path,
  bool unsaved,
});

/// The open documents of the active editor. The workspace shows the strip
/// only while there is something to switch to.
class StudioDocumentTabs extends StatefulWidget {
  const StudioDocumentTabs({
    super.key,
    required this.tabs,
    required this.activeId,
    required this.accent,
    required this.dark,
    required this.closeLabel,
    required this.unsavedLabel,
    required this.onSelect,
    required this.onClose,
  });

  final List<StudioDocumentTab> tabs;
  final Object activeId;
  final Color accent;
  final bool dark;
  final String closeLabel;
  final String unsavedLabel;

  /// Null while an open or save is running.
  final ValueChanged<Object>? onSelect;
  final ValueChanged<Object>? onClose;

  @override
  State<StudioDocumentTabs> createState() => _StudioDocumentTabsState();
}

class _StudioDocumentTabsState extends State<StudioDocumentTabs> {
  final _activeKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _revealActive();
  }

  @override
  void didUpdateWidget(StudioDocumentTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.activeId, widget.activeId) ||
        oldWidget.tabs.length != widget.tabs.length) {
      _revealActive();
    }
  }

  void _revealActive() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _activeKey.currentContext;
      if (!mounted || context == null) return;
      for (final policy in [
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ]) {
        Scrollable.ensureVisible(context, alignmentPolicy: policy);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Material(
    color: widget.dark ? const Color(0xFF1F1F1F) : const Color(0xFFE4E4E4),
    child: SizedBox(
      width: double.infinity,
      child: SingleChildScrollView(
        key: const ValueKey('studio-document-tabs'),
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final (index, tab) in widget.tabs.indexed)
              _tab(context, index, tab),
          ],
        ),
      ),
    ),
  );

  Widget _tab(BuildContext context, int index, StudioDocumentTab tab) {
    final active = identical(tab.id, widget.activeId);
    final onSelect = widget.onSelect;
    final onClose = widget.onClose;
    final foreground = Theme.of(context).colorScheme.onSurface;
    return KeyedSubtree(
      key: active ? _activeKey : ObjectKey(tab.id),
      child: Listener(
        onPointerDown: onClose == null
            ? null
            : (event) {
                if (event.buttons == kMiddleMouseButton) onClose(tab.id);
              },
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: active
                ? (widget.dark ? const Color(0xFF2A2A2A) : Colors.white)
                : Colors.transparent,
            border: Border(
              top: BorderSide(
                color: active ? widget.accent : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                button: true,
                selected: active,
                label: tab.unsaved
                    ? '${tab.name}, ${widget.unsavedLabel}'
                    : tab.name,
                excludeSemantics: true,
                onTap: onSelect == null ? null : () => onSelect(tab.id),
                child: Tooltip(
                  message: tab.path ?? tab.name,
                  child: InkWell(
                    key: ValueKey('document-tab-$index'),
                    canRequestFocus: false,
                    onTap: onSelect == null ? null : () => onSelect(tab.id),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          12,
                          7,
                          4,
                          7,
                        ),
                        child: Text(
                          tab.unsaved ? '${tab.name}*' : tab.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: active
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: foreground,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                key: ValueKey('document-tab-close-$index'),
                tooltip: '${widget.closeLabel}: ${tab.name}',
                onPressed: onClose == null ? null : () => onClose(tab.id),
                icon: const Icon(Icons.close, size: 14),
                color: foreground,
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 26,
                  height: 26,
                ),
              ),
              const SizedBox(width: 2),
            ],
          ),
        ),
      ),
    );
  }
}
