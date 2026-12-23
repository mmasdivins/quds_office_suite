import 'package:flutter/material.dart';

import 'studio_assistant_settings.dart';
import 'studio_strings.dart';

/// Confirms a new external data scope before the first inference request.
Future<bool> confirmStudioAiSharing(
  BuildContext context, {
  required StudioLanguage language,
  required AssistantSettings settings,
  required String dataDescription,
}) async {
  String text(String en, String de, String ar) => switch (language) {
    StudioLanguage.en => en,
    StudioLanguage.de => de,
    StudioLanguage.ar => ar,
  };

  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const ValueKey('assistant-sharing-consent'),
          title: Text(
            text(
              'Share with this AI provider?',
              'Mit diesem KI-Anbieter teilen?',
              'هل تريد المشاركة مع مزود الذكاء الاصطناعي؟',
            ),
          ),
          scrollable: true,
          content: SizedBox(
            width: 440,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  '${settings.provider.label}\n${settings.effectiveBaseUri}',
                ),
                const SizedBox(height: 12),
                Text(dataDescription),
                const SizedBox(height: 12),
                Text(
                  text(
                    'The provider handles this data under its own terms. Permission lasts until you close this assistant or change its sharing settings.',
                    'Der Anbieter verarbeitet diese Daten nach seinen eigenen Bedingungen. Die Freigabe endet, wenn Sie den Assistenten schließen oder die Freigabeeinstellungen ändern.',
                    'يعالج المزود هذه البيانات وفق شروطه. تنتهي الموافقة عند إغلاق المساعد أو تغيير إعدادات المشاركة.',
                  ),
                ),
                if (settings.webSearch) ...[
                  const SizedBox(height: 12),
                  Text(
                    text(
                      'Web search can send queries to Tavily and share its results with the AI provider.',
                      'Die Websuche kann Suchanfragen an Tavily senden und die Ergebnisse mit dem KI-Anbieter teilen.',
                      'يمكن لبحث الويب إرسال الاستعلامات إلى Tavily ومشاركة النتائج مع المزود.',
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
            FilledButton(
              key: const ValueKey('assistant-allow-sharing'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                text(
                  'Allow and send',
                  'Freigeben und senden',
                  'السماح والإرسال',
                ),
              ),
            ),
          ],
        ),
      ) ==
      true;
}
