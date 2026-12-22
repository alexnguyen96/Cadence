import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';

/// Locks text with a secret that only the user's own devices know.
///
/// A locked text is `🔒` followed by base64url of
///
///     version (1) | key id (4) | nonce (12) | AES-256-GCM ciphertext and tag
///
/// The name of the field is authenticated too, so a server cannot move a
/// locked text to another field. Lengths are padded to whole blocks, which
/// leaves a service with only a rough idea of how long a text is.
class Vault {
  Vault._(this._secret)
    : _key = SecretKeyData(_derive(_secret, 'text')),
      _id = Uint8List.fromList(_derive(_secret, 'id').sublist(0, 4));

  factory Vault.create() {
    final random = Random.secure();
    return Vault._(
      Uint8List.fromList(
        List.generate(_secretLength, (_) => random.nextInt(256)),
      ),
    );
  }

  /// Reads a recovery code. Throws a [FormatException] with a message for the
  /// user when it was mistyped.
  factory Vault.fromCode(String code) {
    final digits = <int>[];
    for (final char
        in code
            .toUpperCase()
            .replaceAll(RegExp(r'[\s-]'), '')
            .replaceAll('O', '0')
            .replaceAll(RegExp('[IL]'), '1')
            .split('')) {
      final value = _alphabet.indexOf(char);
      if (char.isEmpty || value < 0) {
        throw const FormatException(
          'A recovery code has only letters and digits',
        );
      }
      digits.add(value);
    }
    if (digits.length != _codeLength) {
      throw const FormatException(
        'A recovery code has 9 groups of 4 characters',
      );
    }
    var bits = 0;
    var count = 0;
    final bytes = <int>[];
    for (final d in digits.take(_secretLength * 8 ~/ 5)) {
      bits = (bits << 5 | d) & 0xffff;
      count += 5;
      if (count >= 8) {
        count -= 8;
        bytes.add(bits >> count & 0xff);
      }
    }
    final vault = Vault._(Uint8List.fromList(bytes));
    if (vault.code.replaceAll('-', '') !=
        digits.map((d) => _alphabet[d]).join()) {
      throw const FormatException('This recovery code has a typing mistake');
    }
    return vault;
  }

  static const mark = '🔒';
  static const _version = 1;
  static const _secretLength = 20;
  static const _codeLength = 36;

  /// Crockford's alphabet, without the letters I, L, O and U.
  static const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static const _headLength = 1 + 4 + 12;
  static const _tagLength = 16;
  static final _cipher = DartAesGcm.with256bits();
  static final _shape = RegExp('^$mark([A-Za-z0-9_-]{66,})\$');

  final Uint8List _secret;
  final SecretKeyData _key;
  final Uint8List _id;

  /// HKDF-SHA256 with one block of output.
  static List<int> _derive(List<int> secret, String purpose) {
    final prk = hash.Hmac(
      hash.sha256,
      utf8.encode('cadence vault'),
    ).convert(secret).bytes;
    return hash.Hmac(
      hash.sha256,
      prk,
    ).convert([...utf8.encode(purpose), 1]).bytes;
  }

  /// The secret as the user writes it down, ending in a checksum.
  String get code {
    final out = StringBuffer();
    void write(List<int> bytes, int length) {
      var bits = 0;
      var count = 0;
      var written = 0;
      for (final b in bytes) {
        bits = (bits << 8 | b) & 0xffff;
        count += 8;
        while (count >= 5 && written < length) {
          count -= 5;
          out.write(_alphabet[bits >> count & 31]);
          written++;
        }
      }
    }

    write(_secret, 32);
    write(_derive(_secret, 'check'), 4);
    final text = out.toString();
    return [for (var i = 0; i < text.length; i += 4) text.substring(i, i + 4)]
        .join('-');
  }

  static bool isSealed(Object? text) =>
      text is String &&
      _shape.hasMatch(text.trim()) &&
      _bytes(text)?.first == _version;

  static Uint8List? _bytes(String text) {
    final body = text.trim().substring(mark.length);
    try {
      return base64Url.decode(base64Url.normalize(body));
    } on FormatException {
      return null;
    }
  }

  /// How many characters [seal] returns for this text.
  static int sealedLength(String text, {int block = 32}) {
    final clear = utf8.encode(text).length + 1;
    final padded = (clear + block - 1) ~/ block * block;
    final bytes = _headLength + padded + _tagLength;
    return mark.length + (bytes * 4 + 2) ~/ 3;
  }

  String seal(String text, String field, {int block = 32}) {
    final clear = utf8.encode(text);
    final padded = Uint8List((clear.length + block) ~/ block * block)
      ..setAll(0, clear)
      ..[clear.length] = 0x80;
    final box = _cipher.encryptSync(
      padded,
      secretKeyData: _key,
      aad: utf8.encode(field),
    );
    return mark +
        base64Url
            .encode([
              _version,
              ..._id,
              ...box.nonce,
              ...box.cipherText,
              ...box.mac.bytes,
            ])
            .replaceAll('=', '');
  }

  /// Null when the text was locked with another key, or changed since.
  String? open(String sealed, String field) {
    if (!isSealed(sealed)) return null;
    final bytes = _bytes(sealed)!;
    if (bytes.length < _headLength + _tagLength + 1) return null;
    for (var i = 0; i < _id.length; i++) {
      if (bytes[1 + i] != _id[i]) return null;
    }
    final tag = bytes.length - _tagLength;
    try {
      final clear = _cipher.decryptSync(
        SecretBox(
          bytes.sublist(_headLength, tag),
          nonce: bytes.sublist(5, _headLength),
          mac: Mac(bytes.sublist(tag)),
        ),
        secretKeyData: _key,
        aad: utf8.encode(field),
      );
      final end = clear.lastIndexOf(0x80);
      return end < 0 ? null : utf8.decode(clear.sublist(0, end));
    } on SecretBoxAuthenticationError {
      return null;
    } on FormatException {
      return null;
    }
  }
}
