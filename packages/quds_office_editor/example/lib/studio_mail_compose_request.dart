import 'studio_mail_draft.dart';

String? _recipient;

/// Addresses the next new message. The mailbox that opens it takes the request.
void requestStudioMailTo(String? address) => _recipient = address;

StudioMailDraft? takeStudioMailRequest() {
  final address = _recipient;
  _recipient = null;
  return address == null
      ? null
      : StudioMailDraft(to: '$address; ', subject: '', body: '');
}
