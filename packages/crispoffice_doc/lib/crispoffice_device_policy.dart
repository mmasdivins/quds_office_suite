import 'src/device_policy_stub.dart'
    if (dart.library.io) 'src/device_policy_io.dart'
    as platform;

/// Restrictions are imposed by the build or the operating system administrator.
/// User preferences, environment variables and CLI flags cannot lift them.
bool get crispOfficeAiAndMcpRestricted =>
    const bool.fromEnvironment('CRISPOFFICE_RESTRICT_AI_AND_MCP') ||
    platform.aiAndMcpRestricted();
