import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:html/dom.dart' as dom;

import 'labels.dart';
import 'presentation.dart';

/// Rich, inert HTML rendering for an admitted [MailReaderPresentation].
///
/// This widget never receives a URL fetcher. Images are resolved only from the
/// already validated [MailReaderPresentation.images] snapshots; remote images
/// are placeholders until the host explicitly loads and admits them. Scripts,
/// forms, frames, CSS resources and event handlers are removed by the
/// sanitizer before this widget sees the fragment.
class MailHtmlMessageBody extends StatelessWidget {
  const MailHtmlMessageBody({
    super.key,
    required this.presentation,
    this.textStyle,
    this.onOpenLink,
    this.onOpenLabelledLink,
    this.onLoadRemoteImages,
    this.onLoadRemoteImage,
    this.remoteImagesLoading = false,
    this.loadingRemoteImage,
    this.remoteImageFailures = const {},
    this.selectionProvidedByAncestor = false,
    this.labels = const MailReaderLabels(),
  });

  final MailReaderPresentation presentation;
  final TextStyle? textStyle;
  final Future<void> Function(Uri target)? onOpenLink;
  final Future<void> Function(Uri target, String label)? onOpenLabelledLink;
  final VoidCallback? onLoadRemoteImages;
  final ValueChanged<Uri>? onLoadRemoteImage;
  final bool remoteImagesLoading;
  final Uri? loadingRemoteImage;
  final Map<Uri, MailRemoteImageFailure> remoteImageFailures;

  /// Use an ancestor selection region so it can also register the scroll view.
  final bool selectionProvidedByAncestor;
  final MailReaderLabels labels;

  @override
  Widget build(BuildContext context) {
    final html = presentation.safeHtml;
    if (html == null) return const SizedBox.shrink();
    final images = _MailHtmlImages(presentation.images);
    // Mail sets its colors for a light page, so a dark theme keeps one here.
    final paper = Theme.of(context).brightness == Brightness.dark;
    final light = ThemeData(brightness: Brightness.light);
    final textStyle = paper
        ? (this.textStyle ?? const TextStyle()).copyWith(
            color: light.colorScheme.onSurface,
          )
        : this.textStyle;
    final body = HtmlWidget(
      html,
      // HtmlWidget caches its rendered node tree for the same source string.
      // Externally admitted images must recreate it so their placeholders are
      // replaced instead of keeping the widget captured on first paint.
      rebuildTriggers: [
        remoteImagesLoading,
        loadingRemoteImage,
        remoteImageFailures,
        presentation.remoteImageUrls,
        onOpenLabelledLink,
        onLoadRemoteImages,
        onLoadRemoteImage,
        labels.loadExternalImage,
        labels.retryExternalImage,
        ...MailRemoteImageFailure.values.map(labels.externalImageFailure),
        labels.externalImageBlocked,
        labels.loadingExternalImages,
        for (final image in presentation.images) image.attachment,
      ],
      textStyle: textStyle,
      factoryBuilder: onOpenLabelledLink == null
          ? null
          : () => _MailLinkFactory(onOpenLabelledLink!),
      onTapUrl: (url) {
        final target = approvedMailLink(url);
        if (target != null) {
          final callback = onOpenLink;
          if (callback != null) {
            unawaited(callback(target));
          }
        }
        // Never fall through to the platform opener or any network action.
        return true;
      },
      customWidgetBuilder: (element) {
        switch (element.localName?.toLowerCase()) {
          case 'img':
            final style = <String, String>{};
            for (final declaration in (element.attributes['style'] ?? '').split(
              ';',
            )) {
              final colon = declaration.indexOf(':');
              if (colon < 0) continue;
              style[declaration.substring(0, colon)] = declaration.substring(
                colon + 1,
              );
            }
            final source = element.attributes['data-mail-remote'];
            final uri = source == null ? null : Uri.tryParse(source);
            final eligible = presentation.remoteImageUrls.contains(uri);
            final image = _MailHtmlImage(
              element: element,
              style: style,
              images: images,
              textStyle: textStyle,
              onLoad: !eligible
                  ? null
                  : onLoadRemoteImage == null
                  ? onLoadRemoteImages
                  : () => onLoadRemoteImage!(uri!),
              loading:
                  eligible &&
                  remoteImagesLoading &&
                  (loadingRemoteImage == null || loadingRemoteImage == uri),
              enabled: !remoteImagesLoading,
              failure: remoteImageFailures[uri],
              labels: labels,
            );
            final centered =
                element.attributes['align'] == 'center' ||
                style['margin-left'] == 'auto' &&
                    style['margin-right'] == 'auto';
            if (centered || style['display'] == 'block') {
              return Align(
                alignment: centered
                    ? Alignment.center
                    : AlignmentDirectional.centerStart,
                child: image,
              );
            }
            return InlineCustomWidget(
              alignment: PlaceholderAlignment.middle,
              child: image,
            );
          case 'iframe':
          case 'object':
          case 'embed':
          case 'video':
          case 'audio':
          case 'form':
            return const SizedBox.shrink();
        }
        return null;
      },
    );
    final selectable = selectionProvidedByAncestor
        ? body
        : SelectionArea(child: body);
    if (!paper) return selectable;
    return Theme(
      data: light,
      child: ColoredBox(
        color: light.colorScheme.surface,
        child: Padding(padding: const EdgeInsets.all(8), child: selectable),
      ),
    );
  }
}

/// Capture the clicked anchor rather than guessing its label from the URL.
final class _MailLinkFactory extends WidgetFactory {
  _MailLinkFactory(this.open);
  final Future<void> Function(Uri, String) open;

  @override
  GestureRecognizer? buildGestureRecognizer(
    BuildTree tree, {
    GestureTapCallback? onTap,
  }) {
    final element = tree.element;
    if (element.localName == 'a' && onTap != null) {
      final target = approvedMailLink(element.attributes['href'] ?? '');
      if (target == null) return null;
      return super.buildGestureRecognizer(
        tree,
        onTap: () => unawaited(open(target, element.text.trim())),
      );
    }
    return super.buildGestureRecognizer(tree, onTap: onTap);
  }
}

final class _MailHtmlImages {
  _MailHtmlImages(List<MailInlineImage> values) {
    for (final image in values) {
      final cid = image.attachment.contentId;
      if (cid != null) byCid[cid] = image;
      if (image.attachment.partPath.startsWith('remote:')) {
        byRemote[image.attachment.partPath.substring(7)] = image;
      }
    }
  }

  final Map<String, MailInlineImage> byCid = {};
  final Map<String, MailInlineImage> byRemote = {};

  MailInlineImage? find(String? cid, String? remote) {
    if (cid != null) return byCid[cid];
    if (remote != null) return byRemote[remote];
    return null;
  }
}

class _MailHtmlImage extends StatelessWidget {
  const _MailHtmlImage({
    required this.element,
    required this.style,
    required this.images,
    this.textStyle,
    required this.onLoad,
    required this.loading,
    required this.enabled,
    required this.failure,
    this.labels = const MailReaderLabels(),
  });

  final dom.Element element;
  final Map<String, String> style;
  final _MailHtmlImages images;
  final TextStyle? textStyle;
  final VoidCallback? onLoad;
  final bool loading;
  final bool enabled;
  final MailRemoteImageFailure? failure;
  final MailReaderLabels labels;

  @override
  Widget build(BuildContext context) {
    final encodedCid = element.attributes['data-mail-cid'];
    String? cid;
    if (encodedCid != null) {
      try {
        cid = Uri.decodeComponent(encodedCid);
      } on FormatException {
        // The text projection also treats malformed CID URLs as unavailable.
      }
    }
    final remote = element.attributes['data-mail-remote'];
    final alt = element.attributes['alt'];
    final image = images.find(cid, remote);
    if (image == null) {
      final isRemote = remote != null;
      final reason = failure == null
          ? null
          : labels.externalImageFailure(failure!);
      final label = isRemote
          ? loading
                ? labels.loadingExternalImages
                : onLoad == null
                ? labels.externalImageBlocked
                : reason == null
                ? labels.loadExternalImage
                : labels.retryExternalImage
          : (alt == null || alt.isEmpty ? 'Inline image unavailable' : alt);
      final style = textStyle?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      );
      Widget placeholder = Container(
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          border: Border.all(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
          borderRadius: BorderRadius.circular(4),
        ),
        // Narrow table cells have no room for the icon and text side by side.
        child: Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Icon(
              isRemote
                  ? Icons.image_outlined
                  : Icons.image_not_supported_outlined,
              size: 18,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (reason != null && !loading) Text(reason, style: style),
                Text(label, style: style),
              ],
            ),
          ],
        ),
      );
      if (isRemote && alt != null && alt.isNotEmpty) {
        placeholder = Tooltip(message: alt, child: placeholder);
      }
      if (onLoad != null && enabled && !loading) {
        return InkWell(
          key: ValueKey<String>('mail-load-remote-$remote'),
          onTap: onLoad,
          child: placeholder,
        );
      }
      return placeholder;
    }
    final natural = Size(image.width.toDouble(), image.height.toDouble());
    // Unlike a LayoutBuilder, this can be measured inside a table cell.
    return CustomSingleChildLayout(
      delegate: _MailImageLayout(
        natural: natural,
        width: style['width'] ?? element.attributes['width'],
        height: style['height'] ?? element.attributes['height'],
        maxWidth: style['max-width'],
      ),
      child: Image.memory(
        image.attachment.content.bytes,
        fit: BoxFit.contain,
        semanticLabel: alt,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) =>
            alt == null ? const SizedBox.shrink() : Text(alt, style: textStyle),
      ),
    );
  }
}

/// Scales an image to its authored size and the available width.
final class _MailImageLayout extends SingleChildLayoutDelegate {
  const _MailImageLayout({
    required this.natural,
    required this.width,
    required this.height,
    required this.maxWidth,
  });

  final Size natural;
  final String? width;
  final String? height;
  final String? maxWidth;

  @override
  Size getSize(BoxConstraints constraints) {
    final available = constraints.maxWidth;
    final width = _dimension(this.width, reference: available);
    final height = _dimension(this.height);
    final maxWidth = _dimension(this.maxWidth, reference: available);
    var scale = width == null && height == null
        ? 1.0
        : math.min(
            width == null ? double.infinity : width / natural.width,
            height == null ? double.infinity : height / natural.height,
          );
    scale = math.min(
      scale,
      math.min(available, maxWidth ?? 4096) / natural.width,
    );
    scale = math.min(scale, 4096 / natural.height);
    return natural * scale;
  }

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.tight(constraints.constrain(getSize(constraints)));

  @override
  bool shouldRelayout(_MailImageLayout old) =>
      old.natural != natural ||
      old.width != width ||
      old.height != height ||
      old.maxWidth != maxWidth;

  double? _dimension(String? value, {double reference = double.infinity}) {
    if (value == null || value == 'auto') return null;
    if (value.endsWith('%')) {
      final percent = double.tryParse(value.substring(0, value.length - 1));
      return percent == null || !reference.isFinite
          ? null
          : reference * (percent.clamp(0, 100) / 100);
    }
    final number = double.tryParse(
      value.endsWith('px') ? value.substring(0, value.length - 2) : value,
    );
    return number?.clamp(0.0, 4096.0);
  }
}
