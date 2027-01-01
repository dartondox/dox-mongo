/// What the app wants from the servers for its reads and writes.
library;

/// Which server of a replica set gets the reads. The names are those of
/// MongoDB.
enum ReadMode {
  primary,
  primaryPreferred,
  secondary,
  secondaryPreferred,
  nearest,
}

/// One tag of a server, eg. `dc` is `ny`.
final class ReadTag {
  const ReadTag(this.name, this.value);

  final String name;
  final String value;

  @override
  bool operator ==(Object other) =>
      other is ReadTag && other.name == name && other.value == value;

  @override
  int get hashCode => Object.hash(name, value);

  @override
  String toString() => '$name:$value';
}

/// Where the reads go.
final class ReadPreference {
  const ReadPreference({
    this.mode = ReadMode.primary,
    this.tagSets = const <List<ReadTag>>[],
    this.maxStaleness,
  });

  final ReadMode mode;

  /// The first set that some server has is used. An empty set is all servers.
  final List<List<ReadTag>> tagSets;

  /// A secondary that is more behind than this gets no reads. Null: no limit.
  final Duration? maxStaleness;
}

/// When a write is done. All null: the default of the server.
final class WriteConcern {
  const WriteConcern({this.nodes, this.tag, this.timeout, this.journal});

  /// This many servers must have the write. 0: nobody waits for an answer.
  final int? nodes;

  /// A name in place of [nodes], eg. `majority`.
  final String? tag;

  /// The longest wait for the other servers.
  final Duration? timeout;

  /// The write must be in the journal on the disk.
  final bool? journal;
}
