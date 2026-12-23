part of 'provider.dart';

/// Microsoft Graph Out-of-Office, folder hierarchy management, and meeting
/// invitation RSVP extensions on [ApiMailCloudProvider]. Gmail accounts return
/// typed [MailProblemCode.unsupported] for these Graph-specific endpoints.
extension _ApiMailCloudGraphExtras on ApiMailCloudProvider {
  Future<MailResult<MailOofSettings>> _getOutOfOffice({
    required bool html,
    required MailOperationLease lease,
  }) {
    if (_gmail) {
      return Future.value(_failure(MailProblemCode.unsupported));
    }
    return _run(lease, MailCloudOperation.outOfOffice, (operation) async {
      final data = await _json(
        operation,
        'GET',
        _graphUri(
          ['mailboxSettings'],
          const {r'$select': 'automaticRepliesSetting'},
        ),
      );
      final raw = data['automaticRepliesSetting'];
      if (raw is! Map<String, Object?>) {
        return (
          state: MailOofState.disabled,
          startTime: null,
          endTime: null,
          internal: null,
          externalKnown: null,
          externalUnknown: null,
        );
      }
      final state = _parseGraphOofStatus(raw['status']);
      final audience = (raw['externalAudience'] as String? ?? 'none')
          .toLowerCase();
      final internalMsg = (raw['internalReplyMessage'] as String?) ?? '';
      final externalMsg = (raw['externalReplyMessage'] as String?) ?? '';
      final isHtml =
          html || internalMsg.contains('<') || externalMsg.contains('<');
      final enabled = state != MailOofState.disabled;
      return (
        state: state,
        startTime: _parseGraphDateTime(raw['scheduledStartDateTime']),
        endTime: _parseGraphDateTime(raw['scheduledEndDateTime']),
        internal: internalMsg.isEmpty && !enabled
            ? null
            : (enabled: enabled, body: internalMsg, html: isHtml),
        externalKnown: audience == 'contactsonly' || audience == 'all'
            ? (enabled: true, body: externalMsg, html: isHtml)
            : (enabled: false, body: externalMsg, html: isHtml),
        externalUnknown: audience == 'all'
            ? (enabled: true, body: externalMsg, html: isHtml)
            : (enabled: false, body: externalMsg, html: isHtml),
      );
    });
  }

  Future<MailResult<MailUnit>> _setOutOfOffice(
    MailOofSettings settings, {
    required MailOperationLease lease,
  }) {
    if (_gmail) {
      return Future.value(_failure(MailProblemCode.unsupported));
    }
    if (settings.state == MailOofState.scheduled &&
        (settings.startTime == null ||
            settings.endTime == null ||
            !settings.endTime!.isAfter(settings.startTime!))) {
      return Future.value(_failure(MailProblemCode.invalidInput));
    }
    return _run(lease, MailCloudOperation.outOfOffice, (operation) async {
      final extUnknown = settings.externalUnknown?.enabled ?? false;
      final extKnown = settings.externalKnown?.enabled ?? false;
      final audience = extUnknown
          ? 'all'
          : extKnown
          ? 'contactsOnly'
          : 'none';
      final extBody =
          settings.externalUnknown?.body ?? settings.externalKnown?.body ?? '';
      final automatic = <String, Object?>{
        'status': _graphOofStatus(settings.state),
        'externalAudience': audience,
        'internalReplyMessage': settings.internal?.body ?? '',
        'externalReplyMessage': extBody,
        if (settings.state == MailOofState.scheduled) ...{
          'scheduledStartDateTime': _formatGraphUtcDateTime(
            settings.startTime!,
          ),
          'scheduledEndDateTime': _formatGraphUtcDateTime(settings.endTime!),
        },
      };
      await _json(
        operation,
        'PATCH',
        _graphUri(['mailboxSettings']),
        body: {'automaticRepliesSetting': automatic},
        mutation: true,
      );
      return MailUnit.value;
    });
  }

  Future<MailResult<MailMailbox>> _createMailFolder({
    required String displayName,
    required String parentId,
    required MailOperationLease lease,
  }) {
    if (_gmail) {
      return Future.value(_failure(MailProblemCode.unsupported));
    }
    final trimmed = displayName.trim();
    if (trimmed.isEmpty ||
        trimmed.length > 255 ||
        trimmed.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      return Future.value(_failure(MailProblemCode.invalidInput));
    }
    final hasParent = parentId.isNotEmpty && parentId != '0';
    if (hasParent && (!_validId(parentId) || parentId.contains('/'))) {
      return Future.value(_failure(MailProblemCode.invalidInput));
    }
    return _run(lease, MailCloudOperation.manageFolders, (operation) async {
      final route = hasParent
          ? ['mailFolders', parentId, 'childFolders']
          : ['mailFolders'];
      final data = await _json(
        operation,
        'POST',
        _graphUri(route),
        body: {'displayName': trimmed},
        mutation: true,
      );
      final id = _text(data['id']);
      final name = _text(data['displayName']);
      return MailMailbox(
        id: MailMailboxId(id, account: account),
        displayName: name,
      );
    });
  }

  Future<MailResult<MailUnit>> _renameMailFolder({
    required MailMailboxId mailbox,
    required String displayName,
    required MailOperationLease lease,
  }) {
    if (_gmail) {
      return Future.value(_failure(MailProblemCode.unsupported));
    }
    final trimmed = displayName.trim();
    if (!_mailboxValid(mailbox) ||
        trimmed.isEmpty ||
        trimmed.length > 255 ||
        trimmed.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      return Future.value(_failure(MailProblemCode.invalidInput));
    }
    return _run(lease, MailCloudOperation.manageFolders, (operation) async {
      await _json(
        operation,
        'PATCH',
        _graphUri(['mailFolders', mailbox.value]),
        body: {'displayName': trimmed},
        mutation: true,
      );
      return MailUnit.value;
    });
  }

  Future<MailResult<MailUnit>> _deleteMailFolder({
    required MailMailboxId mailbox,
    required MailOperationLease lease,
  }) {
    if (_gmail) {
      return Future.value(_failure(MailProblemCode.unsupported));
    }
    if (!_mailboxValid(mailbox)) {
      return Future.value(_failure(MailProblemCode.invalidInput));
    }
    return _run(lease, MailCloudOperation.manageFolders, (operation) async {
      final response = await _request(
        operation,
        'DELETE',
        _graphUri(['mailFolders', mailbox.value]),
        mutation: true,
      );
      if (response.statusCode != 204 && response.statusCode != 200) {
        _fail(MailProblemCode.conflict);
      }
      return MailUnit.value;
    });
  }

  Future<MailResult<String?>> _respondToMeetingMessage(
    MailRemoteIdentity message,
    EwsMeetingResponse response, {
    required MailOperationLease lease,
  }) {
    if (_gmail) {
      return Future.value(_failure(MailProblemCode.unsupported));
    }
    if (!_identityValid(message)) {
      return Future.value(_failure(MailProblemCode.invalidInput));
    }
    final remote = message as MailOpaqueIdentity;
    if (remote.value.contains('/')) {
      return Future.value(_failure(MailProblemCode.invalidInput));
    }
    final actionName = switch (response) {
      EwsMeetingResponse.accept => 'accept',
      EwsMeetingResponse.tentative => 'tentativelyAccept',
      EwsMeetingResponse.decline => 'decline',
    };
    return _run(lease, MailCloudOperation.meetingResponse, (operation) async {
      final msgData = await _json(
        operation,
        'GET',
        _graphUri(
          ['messages', remote.value],
          const {r'$expand': r'microsoft.graph.eventMessage/event($select=id)'},
        ),
      );
      String? eventId;
      final eventObj = msgData['event'];
      if (eventObj is Map<String, Object?> && eventObj['id'] is String) {
        eventId = eventObj['id']! as String;
      }
      if (eventId == null || !_validId(eventId) || eventId.contains('/')) {
        _fail(MailProblemCode.conflict);
      }
      final resp = await _request(
        operation,
        'POST',
        _graphUri(['events', eventId, actionName]),
        body: utf8.encode(jsonEncode(const {'sendResponse': true})),
        mutation: true,
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        _fail(MailProblemCode.conflict);
      }
      return eventId;
    });
  }

  static String _graphOofStatus(MailOofState state) => switch (state) {
    MailOofState.disabled => 'disabled',
    MailOofState.enabled => 'alwaysEnabled',
    MailOofState.scheduled => 'scheduled',
  };

  static MailOofState _parseGraphOofStatus(Object? raw) => switch (raw) {
    'alwaysEnabled' => MailOofState.enabled,
    'scheduled' => MailOofState.scheduled,
    _ => MailOofState.disabled,
  };

  static DateTime? _parseGraphDateTime(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    final dt = raw['dateTime'];
    if (dt is! String || dt.trim().isEmpty) return null;
    final trimmed = dt.trim();
    if (trimmed.endsWith('Z') ||
        RegExp(r'[+-]\d{2}:\d{2}$').hasMatch(trimmed)) {
      return DateTime.tryParse(trimmed)?.toUtc();
    }
    return DateTime.tryParse('${trimmed}Z')?.toUtc();
  }

  static Map<String, Object?> _formatGraphUtcDateTime(DateTime value) {
    final utc = value.toUtc();
    final iso = utc.toIso8601String();
    final trimmed = iso.endsWith('Z') ? iso.substring(0, iso.length - 1) : iso;
    return {'dateTime': trimmed, 'timeZone': 'UTC'};
  }

  Future<MailResult<List<MailServerRule>>> _listInboxRules({
    required MailOperationLease lease,
  }) {
    if (_gmail) return Future.value(_failure(MailProblemCode.unsupported));
    return _run(lease, MailCloudOperation.inboxRules, (operation) async {
      final data = await _json(
        operation,
        'GET',
        _graphUri(['mailFolders', 'inbox', 'messageRules']),
      );
      final items = _array(data['value']);
      return List.unmodifiable([
        for (final raw in items)
          if (raw is Map<String, Object?>) _parseGraphRule(raw),
      ]);
    });
  }

  Future<MailResult<MailServerRule>> _createInboxRule(
    MailServerRule rule, {
    required MailOperationLease lease,
  }) {
    if (_gmail) return Future.value(_failure(MailProblemCode.unsupported));
    final name = rule.displayName.trim();
    if (name.isEmpty ||
        name.length > 255 ||
        name.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      return Future.value(_failure(MailProblemCode.invalidInput));
    }
    return _run(lease, MailCloudOperation.inboxRules, (operation) async {
      final payload = <String, Object?>{
        'displayName': name,
        'sequence': rule.sequence.clamp(1, 999),
        'isEnabled': rule.enabled,
        'conditions': {
          if (rule.senderContains.isNotEmpty)
            'senderContains': rule.senderContains,
          if (rule.subjectContains.isNotEmpty)
            'subjectContains': rule.subjectContains,
        },
        'actions': {
          'moveToFolder': ?rule.moveToFolderId,
          'markAsRead': rule.markAsRead,
          'stopProcessingRules': rule.stopProcessingRules,
        },
      };
      final data = await _json(
        operation,
        'POST',
        _graphUri(['mailFolders', 'inbox', 'messageRules']),
        body: payload,
        mutation: true,
      );
      return _parseGraphRule(data);
    });
  }

  Future<MailResult<MailUnit>> _deleteInboxRule(
    String ruleId, {
    required MailOperationLease lease,
  }) {
    if (_gmail) return Future.value(_failure(MailProblemCode.unsupported));
    if (!_validId(ruleId) || ruleId.contains('/')) {
      return Future.value(_failure(MailProblemCode.invalidInput));
    }
    return _run(lease, MailCloudOperation.inboxRules, (operation) async {
      final res = await _request(
        operation,
        'DELETE',
        _graphUri(['mailFolders', 'inbox', 'messageRules', ruleId]),
        mutation: true,
      );
      if (res.statusCode != 204 && res.statusCode != 200) {
        _fail(MailProblemCode.conflict);
      }
      return MailUnit.value;
    });
  }

  static MailServerRule _parseGraphRule(Map<String, Object?> raw) {
    final cond = raw['conditions'] is Map<String, Object?>
        ? raw['conditions']! as Map<String, Object?>
        : const <String, Object?>{};
    final act = raw['actions'] is Map<String, Object?>
        ? raw['actions']! as Map<String, Object?>
        : const <String, Object?>{};
    List<String> strList(Object? v) => v is List<Object?>
        ? v.whereType<String>().where((s) => s.isNotEmpty).toList()
        : const [];
    return MailServerRule(
      id: raw['id'] as String?,
      displayName: (raw['displayName'] as String?) ?? '',
      enabled: raw['isEnabled'] != false,
      sequence: raw['sequence'] is int ? raw['sequence']! as int : 1,
      senderContains: strList(cond['senderContains']),
      subjectContains: strList(cond['subjectContains']),
      moveToFolderId: act['moveToFolder'] as String?,
      markAsRead: act['markAsRead'] == true,
      stopProcessingRules: act['stopProcessingRules'] == true,
    );
  }
}
