import 'package:quds_mail_core/quds_mail_core.dart';

/// The contact properties that can be shown and edited. Everything else that
/// Exchange stores for a contact stays as it is when the contact is changed.
enum EwsContactField {
  /// Outlook sorts its contact list by this name.
  fileAs('contacts:FileAs', 'FileAs'),
  displayName('contacts:DisplayName', 'DisplayName'),
  givenName('contacts:GivenName', 'GivenName'),
  company('contacts:CompanyName', 'CompanyName'),
  email1('contacts:EmailAddress', 'EmailAddresses', 'EmailAddress1'),
  email2('contacts:EmailAddress', 'EmailAddresses', 'EmailAddress2'),
  email3('contacts:EmailAddress', 'EmailAddresses', 'EmailAddress3'),
  businessPhone('contacts:PhoneNumber', 'PhoneNumbers', 'BusinessPhone'),
  homePhone('contacts:PhoneNumber', 'PhoneNumbers', 'HomePhone'),
  mobilePhone('contacts:PhoneNumber', 'PhoneNumbers', 'MobilePhone'),
  jobTitle('contacts:JobTitle', 'JobTitle'),
  surname('contacts:Surname', 'Surname');

  // Declared in the order in which the Exchange schema expects them.
  const EwsContactField(this.uri, this.element, [this.key]);

  final String uri;
  final String element;

  /// Key within a group such as the e-mail addresses.
  final String? key;

  bool get isEmail => element == 'EmailAddresses';
  bool get isPhone => element == 'PhoneNumbers';
}

/// A personal contact, or a person from the organization's directory.
final class EwsContact {
  EwsContact({this.id, this.revision, Map<EwsContactField, String>? fields})
    : fields = Map.unmodifiable({
        for (final entry
            in (fields ?? const <EwsContactField, String>{}).entries)
          if (entry.value.trim().isNotEmpty) entry.key: entry.value.trim(),
      });

  /// Null for people from the directory, which cannot be changed here.
  final String? id;
  final String? revision;

  /// Only properties that have a value.
  final Map<EwsContactField, String> fields;

  String? operator [](EwsContactField field) => fields[field];

  List<String> get emails => [
    for (final field in EwsContactField.values)
      if (field.isEmail) ?fields[field],
  ];

  /// Names are stored in several properties, and some contacts have only a
  /// company or an address.
  String get label {
    final display = fields[EwsContactField.displayName];
    if (display != null) return display;
    final name = [
      fields[EwsContactField.givenName],
      fields[EwsContactField.surname],
    ].nonNulls.join(' ');
    if (name.isNotEmpty) return name;
    return fields[EwsContactField.company] ?? emails.firstOrNull ?? '';
  }

  @override
  String toString() => 'EwsContact(redacted)';
}

/// Contacts in the mailbox's own Contacts folder and the directory search.
abstract interface class EwsContactProvider {
  MailAccountId get account;

  Future<MailResult<List<EwsContact>>> contacts(MailOperationLease lease);

  /// Finds people in the organization's directory by name or address.
  Future<MailResult<List<EwsContact>>> searchDirectory(
    String query,
    MailOperationLease lease,
  );

  Future<MailResult<EwsContact>> createContact(
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  );

  /// Writes the differences between [observed] and [fields]. Fails with
  /// [MailProblemCode.conflict] when the contact was changed elsewhere.
  Future<MailResult<EwsContact>> updateContact(
    EwsContact observed,
    Map<EwsContactField, String> fields,
    MailOperationLease lease,
  );

  /// Moves the contact to Deleted Items if it is still the observed version.
  Future<MailResult<MailUnit>> deleteContact(
    EwsContact observed,
    MailOperationLease lease,
  );
}
