/// The account changed while a sync was running.
class SyncStopped implements Exception {
  const SyncStopped();
}

/// A problem with a connected service, worded for the user.
class IntegrationException implements Exception {
  const IntegrationException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The service answered, but does not accept this one request. Others may
/// still work, unlike without a connection.
class RequestRefused extends IntegrationException {
  const RequestRefused(super.message, this.status);
  final int status;
}
