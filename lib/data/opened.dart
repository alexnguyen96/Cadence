import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../core/models.dart';
import '../reader/epub.dart';
import 'library.dart';

/// Takes a book file from the device into the library.
Future<Book> addFile(Library library, String name, Uint8List bytes) async {
  final dot = name.lastIndexOf('.');
  final format = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  if (!const {'epub', 'kepub', 'pdf', 'cbz'}.contains(format)) {
    throw FormatException(
      'Cadence opens EPUB, PDF and CBZ files, not '
      '${format.isEmpty ? 'this one' : format.toUpperCase()}.',
    );
  }
  // The same file added twice is one book.
  final id = sha1.convert(bytes).toString().substring(0, 16);
  final known = library.book('${Account.device.id}:$id');
  if (known != null) return known;
  var title = name.substring(0, dot).replaceAll(RegExp(r'[_]+'), ' ').trim();
  var author = '', description = '', language = '';
  Uint8List? cover;
  if (format == 'epub' || format == 'kepub') {
    final Epub book;
    try {
      book = await compute(Epub.open, bytes);
    } on EpubException catch (e) {
      throw FormatException(e.message);
    }
    if (book.title.isNotEmpty) title = book.title;
    author = book.author;
    description = book.description;
    language = book.language;
    if (book.cover case final path?) cover = book.bytes(path);
  }
  return library.addLocal(
    Book(
      account: Account.device.id,
      remote: id,
      title: title,
      author: author,
      description: description,
      language: language,
      format: format,
      size: bytes.length,
      cover: cover == null ? null : '$id-cover',
      added: DateTime.now(),
    ),
    bytes,
    cover,
  );
}
