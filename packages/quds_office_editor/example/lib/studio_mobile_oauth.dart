import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

/// Platform-channel callback hook for RFC 8252 mobile browser authentication
/// (`ASWebAuthenticationSession` on iOS, Android Custom Tabs on Android).
typedef StudioMobileOAuthAuthenticate =
    Future<Uri?> Function(Uri authorizationUri, String callbackScheme);

/// Default reverse-DNS custom callback URI for CrispOffice mobile OAuth2 PKCE
/// (uses `://` to satisfy Microsoft Entra ID as well as iOS/Android handlers).
final Uri studioDefaultMobileOAuthRedirectUri = Uri.parse(
  'com.crispoffice.studio://oauth2redirect',
);

/// Returns true on iOS and Android native builds where RFC 8252 custom-scheme
/// authentication sessions should be used instead of a localhost loopback server.
bool get studioUsesMobileOAuth =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android);

const MethodChannel _mobileOAuthChannel = MethodChannel(
  'crispoffice/mobile_oauth',
);

/// Default native platform-channel implementation invoking
/// `ASWebAuthenticationSession` (iOS) or Android Custom Tabs (Android).
Future<Uri?> studioInvokeMobileWebAuth(
  Uri authorizationUri,
  String callbackScheme,
) async {
  try {
    final raw = await _mobileOAuthChannel.invokeMethod<String>('authenticate', {
      'url': authorizationUri.toString(),
      'callbackScheme': callbackScheme,
    });
    if (raw == null || raw.isEmpty) return null;
    return Uri.tryParse(raw);
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}
