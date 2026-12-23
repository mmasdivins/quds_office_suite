import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import 'studio_strings.dart';

final _dateData = initializeDateFormatting();

extension StudioCalendarStrings on StudioStrings {
  String _text(String en, String de, String ar) => switch (language) {
    StudioLanguage.en => en,
    StudioLanguage.de => de,
    StudioLanguage.ar => ar,
  };

  String get calendarName => _text('Calendar', 'Kalender', 'التقويم');
  String get calendarEvents => _text('Events', 'Termine', 'الأحداث');
  String get calendarUntitled =>
      _text('Untitled event', 'Termin ohne Titel', 'حدث بلا عنوان');
  String get calendarStarts => _text('Starts', 'Beginn', 'البداية');
  String get calendarEnds => _text('Ends', 'Ende', 'النهاية');
  String get calendarThrough => _text('Through', 'Bis', 'حتى');
  String get calendarAllDay => _text('All day', 'Ganztägig', 'طوال اليوم');
  String get calendarRecurrence =>
      _text('Recurrence', 'Wiederholung', 'التكرار');
  String get calendarOccurrence => _text(
    'Occurrence of a recurring event',
    'Einzeltermin einer Terminserie',
    'موعد ضمن حدث متكرر',
  );
  String get calendarEditOccurrence => _text(
    'Changes apply to this occurrence only.',
    'Änderungen gelten nur für diesen Einzeltermin.',
    'تُطبَّق التغييرات على هذا الموعد فقط.',
  );
  String get calendarMeetingSaveOnly => _text(
    'Saving updates your Exchange calendar without notifying attendees.',
    'Beim Speichern wird Ihr Exchange-Kalender aktualisiert. Teilnehmende werden nicht benachrichtigt.',
    'يحدّث الحفظ تقويم Exchange الخاص بك دون إشعار المشاركين.',
  );
  String get calendarEventType => _text('Event type', 'Termintyp', 'نوع الحدث');
  String get calendarMeeting => _text('Meeting', 'Besprechung', 'اجتماع');
  String get calendarStatus => _text('Status', 'Status', 'الحالة');
  String get calendarLocation => _text('Location', 'Ort', 'المكان');
  String get calendarCategories => _text('Categories', 'Kategorien', 'الفئات');
  String get calendarOrganizer =>
      _text('Organizer', 'Organisiert von', 'المنظّم');
  String get calendarAttendees =>
      _text('Attendees', 'Teilnehmende', 'المشاركون');
  String get calendarDescription =>
      _text('Description', 'Beschreibung', 'الوصف');
  String get calendarReadOnly =>
      _text('Read-only', 'Schreibgeschützt', 'للقراءة فقط');
  String get calendarFollowUp => _text(
    'Create follow-up task',
    'Folgeaufgabe erstellen',
    'إنشاء مهمة متابعة',
  );
  String get calendarEdit => _text('Edit', 'Bearbeiten', 'تعديل');
  String get calendarDelete => _text('Delete', 'Löschen', 'حذف');
  String get calendarAccept => _text('Accept', 'Zusagen', 'قبول');
  String get calendarTentative => _text('Tentative', 'Mit Vorbehalt', 'مبدئي');
  String get calendarDecline => _text('Decline', 'Ablehnen', 'رفض');
  String get calendarMeetingResponded => _text(
    'Meeting response sent.',
    'Besprechungsantwort gesendet.',
    'تم إرسال الرد على الاجتماع.',
  );
  String get calendarNewEvent => _text('New event', 'Neuer Termin', 'حدث جديد');
  String get calendarEditEvent =>
      _text('Edit event', 'Termin bearbeiten', 'تعديل الحدث');
  String get calendarSaveEvent =>
      _text('Save event', 'Termin speichern', 'حفظ الحدث');
  String get calendarSavingEvent =>
      _text('Saving…', 'Wird gespeichert…', 'جارٍ الحفظ…');
  String get calendarDeleteEvent =>
      _text('Delete event', 'Termin löschen', 'حذف الحدث');
  String get calendarConfirmDelete =>
      _text('Delete event?', 'Termin löschen?', 'هل تريد حذف الحدث؟');
  String get calendarChooseEventCalendar => _text(
    'Create in calendar',
    'Kalender für den Termin auswählen',
    'اختيار تقويم الحدث',
  );
  String get calendarStartDate =>
      _text('Start date', 'Startdatum', 'تاريخ البداية');
  String get calendarEndDate => _text('End date', 'Enddatum', 'تاريخ النهاية');
  String get calendarRemoveEnd =>
      _text('Remove end', 'Ende entfernen', 'إزالة النهاية');
  String get calendarAddEnd =>
      _text('Add end', 'Ende hinzufügen', 'إضافة نهاية');
  String get calendarCategoryHint => _text(
    'Search or add a category',
    'Kategorie suchen oder hinzufügen',
    'ابحث عن فئة أو أضفها',
  );
  String get calendarAddCategory =>
      _text('Add category', 'Kategorie hinzufügen', 'إضافة فئة');

  String get _calendarLocale {
    // The local intl tables are installed synchronously.
    _dateData.ignore();
    return language.name;
  }

  String calendarDateLabel(DateTime date) =>
      DateFormat.MMMEd(_calendarLocale).format(date);

  String calendarFullDate(DateTime date) =>
      DateFormat.yMMMMEEEEd(_calendarLocale).format(date);

  String calendarTimeLabel(DateTime date, {required bool use24Hours}) =>
      (use24Hours
              ? DateFormat.Hm(_calendarLocale)
              : DateFormat.jm(_calendarLocale))
          .format(date);

  String calendarEventStatus(String value) => switch (value.toUpperCase()) {
    'ACCEPTED' => _text('Accepted', 'Zugesagt', 'مقبول'),
    'DECLINED' => _text('Declined', 'Abgesagt', 'مرفوض'),
    'TENTATIVE' => _text('Tentative', 'Vorläufig', 'مبدئي'),
    'CONFIRMED' => _text('Confirmed', 'Bestätigt', 'مؤكد'),
    'CANCELLED' => _text('Cancelled', 'Abgesagt', 'ملغى'),
    'NEEDS-ACTION' => _text(
      'Awaiting response',
      'Antwort ausstehend',
      'بانتظار الرد',
    ),
    'DELEGATED' => _text('Delegated', 'Delegiert', 'مفوّض'),
    _ => value,
  };

  String get calendarEventCreated =>
      _text('Event created.', 'Termin erstellt.', 'تم إنشاء الحدث.');
  String get calendarEventSaved =>
      _text('Event saved.', 'Termin gespeichert.', 'تم حفظ الحدث.');
  String get calendarEventDeleted =>
      _text('Event deleted.', 'Termin gelöscht.', 'تم حذف الحدث.');
  String get calendarTitleRequired => _text(
    'Enter an event title.',
    'Geben Sie einen Titel für den Termin ein.',
    'أدخل عنوانًا للحدث.',
  );
  String get calendarTimeSkipped => _text(
    'That local time is skipped when the clocks change.',
    'Diese Uhrzeit entfällt bei der Zeitumstellung.',
    'يتم تجاوز هذا الوقت المحلي عند تغيير الساعة.',
  );
  String get calendarTimeRepeated => _text(
    'That local time occurs twice. Choose another time.',
    'Diese Uhrzeit tritt bei der Zeitumstellung zweimal auf. Wählen Sie eine andere Uhrzeit.',
    'يتكرر هذا الوقت المحلي مرتين. اختر وقتًا آخر.',
  );
  String get calendarEndDayInvalid => _text(
    'The last day must be on or after the first day.',
    'Der letzte Tag darf frühestens der erste Tag sein.',
    'يجب أن يكون اليوم الأخير في اليوم الأول أو بعده.',
  );
  String get calendarEndTimeInvalid => _text(
    'The end time must be after the start time.',
    'Das Ende muss nach dem Beginn liegen.',
    'يجب أن يكون وقت النهاية بعد وقت البداية.',
  );
  String get calendarCategoryLimit => _text(
    'Use up to 32 categories of 255 characters each.',
    'Verwenden Sie bis zu 32 Kategorien mit jeweils höchstens 255 Zeichen.',
    'استخدم ما يصل إلى 32 فئة، بحد أقصى 255 حرفًا لكل فئة.',
  );
  String get calendarInvalidDate => _text(
    'Choose a valid date and time.',
    'Wählen Sie ein gültiges Datum und eine gültige Uhrzeit.',
    'اختر تاريخًا ووقتًا صالحين.',
  );
  String get calendarUncertainEdit => _text(
    'Check the calendar for the change before trying again.',
    'Prüfen Sie vor einem erneuten Versuch, ob die Änderung im Kalender vorhanden ist.',
    'تحقق من ظهور التغيير في التقويم قبل إعادة المحاولة.',
  );
  String get calendarGrantExpired => _text(
    'The live grant has expired or was revoked.',
    'Die aktuelle Freigabe ist abgelaufen oder wurde widerrufen.',
    'انتهت صلاحية الإذن الحالي أو تم إلغاؤه.',
  );
  String get calendarWriteUncertain => _text(
    'The server may have applied the change. Refresh the calendar and check before trying again.',
    'Der Server hat die Änderung möglicherweise übernommen. Aktualisieren und prüfen Sie den Kalender vor einem erneuten Versuch.',
    'ربما طبّق الخادم التغيير. حدّث التقويم وتحقق قبل إعادة المحاولة.',
  );
  String get calendarWriteConflict => _text(
    'The event changed on the server. Refresh the calendar.',
    'Der Termin wurde auf dem Server geändert. Aktualisieren Sie den Kalender.',
    'تغيّر الحدث على الخادم. حدّث التقويم.',
  );
  String get calendarWriteUnsupported => _text(
    'This event contains recurrence, invitations or date settings that require a different editor.',
    'Dieser Termin enthält Wiederholungen, Einladungen oder Datumseinstellungen, die einen anderen Editor erfordern.',
    'يتضمن هذا الحدث تكرارًا أو دعوات أو إعدادات تاريخ تتطلب محررًا آخر.',
  );
  String get calendarWritePermissionDenied => _text(
    'This calendar does not allow that change.',
    'Dieser Kalender erlaubt diese Änderung nicht.',
    'لا يسمح هذا التقويم بهذا التغيير.',
  );
  String get calendarWriteInvalid => _text(
    'Check the event title and dates.',
    'Prüfen Sie den Titel und die Termindaten.',
    'تحقق من عنوان الحدث وتواريخه.',
  );
  String get calendarRetryLater => _text(
    'The calendar server asked to retry later.',
    'Der Kalenderserver hat um einen späteren Versuch gebeten.',
    'طلب خادم التقويم إعادة المحاولة لاحقًا.',
  );
  String get calendarWriteStale => _text(
    'The calendar changed while you were editing. Refresh to continue.',
    'Der Kalender wurde während der Bearbeitung geändert. Aktualisieren Sie den Kalender, um fortzufahren.',
    'تغيّر التقويم أثناء التعديل. حدّثه للمتابعة.',
  );
  String get calendarReconnect => _text(
    'Reconnect the calendar account.',
    'Verbinden Sie das Kalenderkonto erneut.',
    'أعد ربط حساب التقويم.',
  );
  String get calendarWriteFailed => _text(
    'The calendar change could not be completed.',
    'Die Kalenderänderung konnte nicht abgeschlossen werden.',
    'تعذر إكمال تغيير التقويم.',
  );
}
