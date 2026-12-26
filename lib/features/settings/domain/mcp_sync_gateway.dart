final class McpSyncFailure implements Exception {
  const McpSyncFailure();
}

abstract interface class McpSyncGateway {
  Future<void> sync({
    String? profilesRoot,
    bool globalOnly = false,
    bool recordActivity = false,
  });
}
