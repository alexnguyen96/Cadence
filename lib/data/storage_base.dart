abstract interface class Storage {
  Future<String?> read(String name);

  /// Replaces the document in one step, so a crash leaves the old or the new
  /// version but never half of one.
  Future<void> write(String name, String contents);

  Future<void> delete(String name);
}

class MemoryStorage implements Storage {
  final files = <String, String>{};
  @override
  Future<String?> read(String name) async => files[name];
  @override
  Future<void> write(String name, String contents) async =>
      files[name] = contents;
  @override
  Future<void> delete(String name) async => files.remove(name);
}
