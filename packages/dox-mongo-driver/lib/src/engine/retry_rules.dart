import 'dart:math';

import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:dox_mongo_driver/src/engine/server.dart';
import 'package:dox_mongo_driver/src/exceptions.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/url/mongo_settings.dart';

/// What to do with a command that failed, with the rules of the MongoDB specs
/// `retryable-writes`, `retryable-reads`, `transactions` and
/// `client-backpressure`.
final class RetryRules {
  RetryRules(this._command, MongoException error, this._settings)
    : _error = _withLabels(_command, error, _settings);

  final Command<Object?> _command;

  /// Null: nothing is known of the servers, so nothing was sent.
  final MongoSettings? _settings;

  /// With the labels of the driver.
  final MongoException _error;

  static const String _canWriteAgain = 'RetryableWriteError';
  static const String _wroteNothing = 'NoWritesPerformed';
  static const String _overloaded = 'SystemOverloadedError';
  static const String _retryable = 'RetryableError';

  /// The server can still work on the command.
  static bool hasNoAnswer(MongoException error) =>
      error is MongoConnectionException ||
      error is MongoTimeoutException ||
      error is MongoCancelledException;

  bool get _isNetwork => _error is MongoConnectionException;

  static bool _isInTransaction(Command<Object?> command) =>
      command.retry != Retry.end && (command.session?.isInTransaction ?? false);

  // ---- labels ----

  static MongoException _withLabels(
    Command<Object?> command,
    MongoException error,
    MongoSettings? settings,
  ) {
    bool isNetwork = error is MongoConnectionException;
    MongoException result = error;
    if (isNetwork && command.server != null && command.sentOn == null) {
      // The server did not take the connection: it can have too much to do.
      if (!MongoServer.isOfLogin(error) && !error.message.startsWith('TLS')) {
        result = result.withLabel(_overloaded).withLabel(_retryable);
      }
    }
    if (_isInTransaction(command)) {
      return hasNoAnswer(error) && error is! MongoCancelledException
          ? result.withLabel(MongoException.transient)
          : result;
    }
    bool isWrite =
        command.retry == Retry.end ||
        command.retry == Retry.write && (settings?.retryWrites ?? false);
    if (isNetwork && isWrite && command.server != null) {
      result = result.withLabel(_canWriteAgain);
    }
    return result;
  }

  static const int _maxTimeExpired = 50;

  /// The write concern itself is wrong, so the commit is done.
  static const Set<int> _badConcern = <int>{79, 100};

  /// Nobody knows if the transaction is committed.
  bool get _isUnknownCommit {
    MongoException error = _error;
    if (hasNoAnswer(error) || error.hasLabel(_canWriteAgain)) return true;
    if (error is! MongoServerException) return false;
    return error.code == _maxTimeExpired ||
        error is MongoWriteException &&
            error.concernError != null &&
            !_badConcern.contains(error.code);
  }

  /// The error for the app.
  MongoException get labeled {
    MongoException result = failure;
    return _command.isCommit && _isUnknownCommit
        ? result.withLabel(MongoException.unknownCommit)
        : result;
  }

  /// The error that says most: the last one of an attempt that can have done
  /// something.
  MongoException get failure {
    MongoException? before = _command.failure;
    if (before == null) return _error;
    bool wasTried =
        _error is MongoServerException ||
        _isNetwork && _command.sentOn != null ||
        _error is MongoTimeoutException ||
        _error is MongoCancelledException;
    return wasTried && !_error.hasLabel(_wroteNothing) ? _error : before;
  }

  // ---- retry ----

  static const Set<int> _readCodes = <int>{
    ...<int>{6, 7, 89, 91, 134, 189, 262},
    ...<int>{9001, 10107, 11600, 11602, 13435, 13436},
  };

  /// The server did nothing, as it has too much to do.
  bool get isOverload => _error.hasLabel(_overloaded);

  /// The most retries when the server has too much to do.
  static const int _maxOverload = 2;

  bool get canRetry {
    if (isOverload) _command.maxAttempts = _maxOverload;
    if (_command.attempt >= _command.maxAttempts || !_command.hasSession) {
      return false;
    }
    if (isOverload && _error.hasLabel(_retryable)) return _isOn;
    if (_isInTransaction(_command)) return false;
    return switch (_command.retry) {
      Retry.none => false,
      Retry.read =>
        _settings!.retryReads &&
            switch (_error) {
              MongoConnectionException() => true,
              MongoServerException(:int code) => _readCodes.contains(code),
              _ => false,
            },
      Retry.write =>
        _settings!.retryWrites &&
            // without a number the write would be done two times
            (_command.isNumbered || _command.sentOn == null) &&
            _error.hasLabel(_canWriteAgain),
      Retry.end => _error.hasLabel(_canWriteAgain),
    };
  }

  /// The server did nothing, so each command can go again. Only the options of
  /// the connection string say no.
  bool get _isOn {
    bool reads = _settings!.retryReads;
    bool writes = _settings.retryWrites;
    return switch (_command.retry) {
      Retry.read => reads,
      Retry.write => writes,
      Retry.end => true,
      // `runCommand` can be both
      Retry.none =>
        (reads || _command.concern.writes) &&
            (writes || _command.concern == Concern.read),
    };
  }

  static final Random _random = Random();
  static const int _basePause = 100;
  static const int _maxPause = 10000;

  /// The time before the retry, a random one: else all clients come back at the
  /// same time.
  Duration get pause {
    if (!isOverload) return Duration.zero;
    int base = _command.baseBackoff ?? 0;
    if (base <= 0) base = _basePause;
    num most = min(_maxPause, base * pow(2, _command.attempt + 1));
    return Duration(microseconds: (_random.nextDouble() * most * 1000).round());
  }
}
