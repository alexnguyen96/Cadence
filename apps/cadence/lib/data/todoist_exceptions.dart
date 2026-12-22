sealed class TodoistException implements Exception {
  const TodoistException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The device is offline or Todoist did not answer.
class TodoistUnreachable extends TodoistException {
  const TodoistUnreachable() : super('Todoist can’t be reached right now');
}

class TodoistUnauthorized extends TodoistException {
  const TodoistUnauthorized() : super('Todoist did not accept this sign-in');
}

class TodoistBusy extends TodoistException {
  const TodoistBusy(this.retryAfter) : super('Todoist asked us to slow down');
  final Duration retryAfter;
}

class TodoistFailure extends TodoistException {
  const TodoistFailure(super.message, {this.tag, this.status});
  final String? tag;
  final int? status;
}
