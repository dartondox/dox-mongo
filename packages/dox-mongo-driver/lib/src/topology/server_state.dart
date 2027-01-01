import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/url/concerns.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';
import 'package:dox_mongo_driver/src/url/mongo_url.dart';

/// What a server is in its replica set, with the names of the MongoDB spec
/// `server-discovery-and-monitoring`.
enum ServerKind {
  unknown('no answer yet'),
  standalone('a single server'),
  mongos('a mongos'),
  primary('the primary'),
  secondary('a secondary'),
  arbiter('an arbiter'),

  /// A member that takes no commands now, eg. a hidden one.
  other('a member that takes no commands now'),

  /// A member with no config yet.
  ghost('a member with no replica set yet');

  const ServerKind(this.text);

  /// For the error when no server can take a command.
  final String text;

  bool get isMember => index >= primary.index;

  bool get hasData =>
      this == primary ||
      this == secondary ||
      this == standalone ||
      this == mongos;
}

/// A number that a server counts up with each change of its state. It tells
/// which one of two answers is newer.
final class TopologyVersion {
  const TopologyVersion(this.process, this.counter);

  /// Null when [value] has not the right form.
  static TopologyVersion? of(BsonValue? value) => switch (value) {
    BsonDocument() => switch ((value['processId'], value['counter'])) {
      (
        ObjectId process,
        BsonInt64(value: int counter) || BsonInt32(value: int counter),
      ) =>
        TopologyVersion(process, counter),
      _ => null,
    },
    _ => null,
  };

  /// Another one after each start of the server.
  final ObjectId process;
  final int counter;

  /// Negative: this one is older, or they can not be compared.
  int compareTo(TopologyVersion? other) =>
      other == null || other.process != process ? -1 : counter - other.counter;

  void write(BsonWriter out) => out
    ..startDocument('topologyVersion')
    ..writeObjectId('processId', process)
    // the server takes only an int64
    ..writeValue('counter', BsonInt64(counter))
    ..end();
}

/// What is known of one server, from its last answer to `hello`. It never
/// changes.
final class ServerState {
  /// Nothing is known. [error]: why, when something went wrong.
  const ServerState.unknown(
    this.host, {
    this.error,
    this.topologyVersion,
    this.number = 0,
    this.isHung = false,
  }) : kind = ServerKind.unknown,
       hello = null,
       setName = null,
       setVersion = null,
       electionId = null,
       me = null,
       members = const <MongoHost>{},
       tags = const <ReadTag>[],
       lastWrite = 0,
       oldestWire = 0,
       newestWire = 0,
       sessionMinutes = null,
       checkedAt = 0,
       roundTrip = 0;

  ServerState._(
    this.host,
    BsonDocument this.hello, {
    required this.kind,
    required this.members,
    required this.tags,
    required this.checkedAt,
    required this.roundTrip,
    required this.number,
  }) : error = null,
       isHung = false,
       topologyVersion = TopologyVersion.of(hello['topologyVersion']),
       setName = hello.getStringOrNull('setName'),
       setVersion = hello.getIntOrNull('setVersion'),
       electionId = hello.getObjectIdOrNull('electionId'),
       me = hello.getStringOrNull('me')?.toLowerCase(),
       lastWrite = switch (hello['lastWrite']) {
         BsonDocument write => switch (write['lastWriteDate']) {
           BsonDateTime(:int milliseconds) => milliseconds,
           _ => 0,
         },
         _ => 0,
       },
       oldestWire = hello.getIntOrNull('minWireVersion') ?? 0,
       newestWire = hello.getIntOrNull('maxWireVersion') ?? 0,
       sessionMinutes = hello.getIntOrNull('logicalSessionTimeoutMinutes');

  /// Reads the answer [hello] of [host]. Throws a [MongoException] when it makes
  /// no sense.
  ///
  /// [checkedAt]: when it came, in milliseconds since 1970. [roundTrip]: the
  /// usual time of an answer, in microseconds.
  factory ServerState.fromHello(
    MongoHost host,
    BsonDocument hello, {
    int checkedAt = 0,
    int roundTrip = 0,
    int number = 0,
  }) => ServerState._(
    host,
    hello,
    kind: _kindOf(hello),
    members: _membersOf(hello),
    tags: _tagsOf(hello.getDocumentOrNull('tags')),
    checkedAt: checkedAt,
    roundTrip: roundTrip,
    number: number,
  );

  final MongoHost host;
  final ServerKind kind;

  /// Null for an unknown one.
  final BsonDocument? hello;

  final String? error;

  /// It took the question and gave no answer in time, so the commands that wait
  /// there get none either.
  final bool isHung;
  final TopologyVersion? topologyVersion;
  final String? setName;
  final int? setVersion;
  final ObjectId? electionId;

  /// The name that the server has for itself.
  final String? me;

  /// All members of the set that this one knows.
  final Set<MongoHost> members;
  final List<ReadTag> tags;

  /// The time of the last write that it has, in milliseconds since 1970.
  final int lastWrite;
  final int oldestWire;
  final int newestWire;

  /// How long a session can be idle. Null: it has none.
  final int? sessionMinutes;
  final int checkedAt;
  final int roundTrip;

  /// Another one for each news of this server, see `Cluster`.
  final int number;

  static ServerKind _kindOf(BsonDocument hello) {
    if (hello.getBoolOrNull('isreplicaset') ?? false) return ServerKind.ghost;
    if (hello.getStringOrNull('msg') == 'isdbgrid') return ServerKind.mongos;
    if (hello.getStringOrNull('setName') == null) return ServerKind.standalone;
    bool isPrimary =
        hello.getBoolOrNull('isWritablePrimary') ??
        hello.getBoolOrNull('ismaster') ??
        false;
    if (isPrimary) return ServerKind.primary;
    if (hello.getBoolOrNull('hidden') ?? false) return ServerKind.other;
    if (hello.getBoolOrNull('secondary') ?? false) return ServerKind.secondary;
    if (hello.getBoolOrNull('arbiterOnly') ?? false) return ServerKind.arbiter;
    return ServerKind.other;
  }

  /// A replica set has at most 50. A bad server must not make us watch a
  /// million.
  static const int _maxMembers = 100;

  static Set<MongoHost> _membersOf(BsonDocument hello) {
    Set<MongoHost> members = <MongoHost>{};
    for (String name in const <String>['hosts', 'passives', 'arbiters']) {
      for (BsonValue host
          in hello.getArrayOrNull(name)?.values ?? const <BsonValue>[]) {
        if (host is! BsonString) throw _bad('a host that is no text');
        members.add(_hostOf(host.value));
        if (members.length > _maxMembers) throw _bad('too many hosts');
      }
    }
    return members;
  }

  static MongoHost _hostOf(String text) {
    try {
      return MongoUrl.readHost(text, 1);
    } on MongoException {
      throw _bad('a host that is not valid');
    }
  }

  static List<ReadTag> _tagsOf(BsonDocument? tags) => <ReadTag>[
    if (tags != null)
      for (String name in tags.names) ReadTag(name, tags.getString(name)),
  ];

  static MongoException _bad(String why) =>
      MongoException('bad answer to hello: it has $why');

  /// The server can be used with another [roundTrip] now.
  ServerState timed(int roundTrip) => ServerState.fromHello(
    host,
    hello!,
    checkedAt: checkedAt,
    roundTrip: roundTrip,
    number: number,
  );

  ServerState numbered(int number) {
    BsonDocument? hello = this.hello;
    return hello == null
        ? ServerState.unknown(
            host,
            error: error,
            topologyVersion: topologyVersion,
            number: number,
            isHung: isHung,
          )
        : ServerState.fromHello(
            host,
            hello,
            checkedAt: checkedAt,
            roundTrip: roundTrip,
            number: number,
          );
  }

  // ---- for the other isolates ----

  void write(BsonWriter out) {
    BsonDocument? hello = this.hello;
    out
      ..startDocument()
      ..writeString('host', host.host)
      ..writeInt('port', host.port)
      ..writeInt('number', number);
    if (hello != null) {
      out
        ..writeDocument('hello', hello)
        ..writeInt('at', checkedAt)
        ..writeInt('trip', roundTrip);
    } else {
      if (error != null) out.writeString('error', error!);
      if (isHung) out.writeBool('isHung', true);
      topologyVersion?.write(out);
    }
    out.end();
  }

  factory ServerState.read(BsonDocument from) {
    MongoHost host = MongoHost(from.getString('host'), from.getInt('port'));
    BsonDocument? hello = from.getDocumentOrNull('hello');
    return hello == null
        ? ServerState.unknown(
            host,
            error: from.getStringOrNull('error'),
            topologyVersion: TopologyVersion.of(from['topologyVersion']),
            number: from.getInt('number'),
            isHung: from['isHung'] != null,
          )
        : ServerState.fromHello(
            host,
            hello,
            checkedAt: from.getInt('at'),
            roundTrip: from.getInt('trip'),
            number: from.getInt('number'),
          );
  }

  /// For an error: no secret is in it.
  @override
  String toString() => '$host: ${error ?? kind.text}';
}
