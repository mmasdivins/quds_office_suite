part of 'cli.dart';

String _storeHint(CredentialStore store) => switch (store) {
  CredentialStore.system when Platform.isWindows => 'Windows account',
  CredentialStore.system when Platform.isMacOS => 'login keychain',
  CredentialStore.system => 'Secret Service keyring',
  CredentialStore.keychain => 'keychain file (macOS)',
  CredentialStore.vault => 'encrypted file with a master password',
  CredentialStore.session => 'nothing is saved',
};

final class _CredentialsShow extends _Command {
  _CredentialsShow(super.context);
  @override
  final name = 'show';
  @override
  final description = 'Show where passwords are kept.';

  @override
  Future<void> run() async {
    final choice = await context.choice();
    final location = context.stores.location(choice);
    final shared = CredentialStores.sharedWithApp(choice.store);
    if (asJson) {
      return context.json({
        'store': choice.store.name,
        'location': location,
        'sharedWithApp': shared,
      });
    }
    context.out
      ..writeln('Store:    ${choice.store.name}')
      ..writeln('Location: $location');
    if (!shared && choice.store == CredentialStore.system) {
      context.out.writeln(
        'The Mac app keeps its system store private. To share accounts with '
        'it, use a keychain file or the vault.',
      );
    }
  }
}

final class _CredentialsUse extends _Command {
  _CredentialsUse(super.context) {
    argParser.addFlag(
      'copy',
      negatable: false,
      help: 'Copy the saved accounts to the new store.',
    );
  }
  @override
  final name = 'use';
  @override
  final description = [
    'Choose where CrispOffice and this program keep passwords.',
    for (final store in CredentialStore.values)
      '  ${store.name.padRight(9)} ${_storeHint(store)}',
  ].join('\n');
  @override
  String get invocation =>
      'crispoffice [--keychain FILE] credentials use <store> [--copy]';

  @override
  Future<void> run() async {
    final wanted = onlyArgument;
    final store = CredentialStore.values
        .where((store) => store.name == wanted)
        .firstOrNull;
    if (store == null) usageException('Unknown store "$wanted".');
    final keychain = globalResults!.option('keychain');
    final choice = (
      store: store,
      keychain: keychain == null ? null : p.absolute(keychain),
    );
    final saved = argResults!.flag('copy')
        ? await (await AccountCatalog.open(context.currentStore)).export()
        : const <String, String>{};
    final opened = await context.stores.open(
      choice,
      context.askPassword,
      create: true,
    );
    // Proves that the store works before the app is pointed at it.
    if (store != CredentialStore.session) {
      await opened.read(AccountCatalog.key);
    }
    if (saved.isNotEmpty) await opened.update(saved);
    await context.stores.select(choice);
    if (asJson) {
      return context.json({'store': store.name, 'copied': saved.isNotEmpty});
    }
    context.out.writeln(
      'CrispOffice now uses the ${store.name} store. '
      'Restart the app if it is open.',
    );
  }
}
