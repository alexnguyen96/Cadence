import 'dart:async';

import 'package:http/http.dart' as http;

/// Whether the network failed, not the service. iOS closes the connections of
/// an app in the background, so this also happens with a good network: the
/// first request afterwards finds "Bad file descriptor" or no answer at all.
bool connectionLost(Object error) =>
    error is TimeoutException ||
    error is http.ClientException ||
    RegExp('SocketException|during handshake').hasMatch('$error');

/// Sends [request] and reads the whole answer.
Future<http.Response> answerTo(http.Client client, http.BaseRequest request) =>
    client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 25));

/// Runs [request] a second time when it met a dead connection. Only for
/// requests that may reach the service twice, such as reading.
Future<T> steady<T>(Future<T> Function() request) async {
  try {
    return await request();
  } catch (e) {
    if (e is TimeoutException || !connectionLost(e)) rethrow;
    await Future<void>.delayed(const Duration(seconds: 1));
    return request();
  }
}
