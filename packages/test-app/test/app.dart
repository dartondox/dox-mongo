import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// The app in a process of its own.
final class App {
  App._(this._process, this._port);

  final Process _process;
  final int _port;
  final HttpClient _client = HttpClient();

  static Future<App> start(Map<String, String> environment) async {
    ServerSocket free = await ServerSocket.bind('127.0.0.1', 0);
    int port = free.port;
    await free.close();
    Process process = await Process.start(
      Platform.resolvedExecutable,
      <String>['run', 'bin/server.dart'],
      environment: <String, String>{...environment, 'APP_PORT': '$port'},
    );
    process.stderr.listen(stderr.add);
    // all isolates: before that, a SIGTERM just ends the process
    int wanted = environment['APP_ISOLATE_GROUPS'] == 'true' ? 4 : 1;
    Completer<void> isReady = Completer<void>();
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((String line) {
          if (line == 'ready' && --wanted == 0) isReady.complete();
        });
    try {
      await isReady.future.timeout(const Duration(seconds: 60));
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      rethrow;
    }
    return App._(process, port);
  }

  /// The status and the JSON of the answer.
  Future<(int, Object?)> send(
    String method,
    String path, [
    Map<String, String>? body,
  ]) async {
    HttpClientRequest request = await _client.open(
      method,
      '127.0.0.1',
      _port,
      path,
    );
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    HttpClientResponse answer = await request.close();
    return (
      answer.statusCode,
      jsonDecode(await utf8.decodeStream(answer)) as Object?,
    );
  }

  Future<int> stop() {
    _client.close(force: true);
    _process.kill();
    return _process.exitCode.timeout(const Duration(seconds: 20));
  }
}
