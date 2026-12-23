/// Stable categories for assistant errors. Messages never include response
/// bodies, request headers, document contents, or credentials.
enum AssistantErrorCode {
  configuration,
  authentication,
  quota,
  network,
  timeout,
  cancelled,
  invalidResponse,
  requestTooLarge,
  responseTooLarge,
  outputLimit,
  provider,
  storage,
}

/// A diagnostic safe to show in the assistant panel.
class AssistantException implements Exception {
  const AssistantException(this.code, this.message, {this.statusCode});

  final AssistantErrorCode code;
  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}
