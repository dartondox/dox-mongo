part of 'model.dart';

/// One value of the field of `groupBy()`, and the result for it.
final class Group<K, V> {
  const Group(this.key, this.value);

  /// Null: the documents with no such field.
  final K? key;
  final V value;
}

/// The groups of `groupBy()`. Each method runs one query, and gives the groups
/// in the order of their keys.
final class GroupedQuery<M extends Model<M>, K> {
  const GroupedQuery._(this._query, this._path, this._codec);

  final QueryBuilder<M> _query;
  final String _path;
  final ValueCodec<K> _codec;

  /// How many documents each group has.
  Future<List<Group<K, int>>> count() =>
      _sum<int>(const _Accumulator(r'$sum', null), const IntCodec(), 0);

  /// The sum of [field] in each group.
  Future<List<Group<K, V>>> sum<V extends num>(ReadField<M, V> field) =>
      _sum<V>(
        _Accumulator(r'$sum', QueryBuilder._pathOf(field)),
        field.$codec,
        (field.$codec is IntCodec ? 0 : 0.0) as V,
      );

  /// The average of [field] in each group. Null when no document has it.
  Future<List<Group<K, double?>>> avg<V extends num>(ReadField<M, V> field) =>
      _groups<double>(
        r'$avg',
        QueryBuilder._pathOf(field),
        const DoubleCodec(),
      );

  /// The smallest value of [field] in each group. Null when no document has it.
  Future<List<Group<K, V?>>> min<V>(ReadField<M, V> field) =>
      _groups<V>(r'$min', QueryBuilder._pathOf(field), field.$codec);

  /// The biggest value of [field] in each group. Null when no document has it.
  Future<List<Group<K, V?>>> max<V>(ReadField<M, V> field) =>
      _groups<V>(r'$max', QueryBuilder._pathOf(field), field.$codec);

  Future<List<Group<K, V?>>> _groups<V>(
    String operator,
    String path,
    ValueCodec<V> codec,
  ) => _query._groups<K, V>(_path, _Accumulator(operator, path), _codec, codec);

  // a sum is never null
  Future<List<Group<K, V>>> _sum<V>(
    _Accumulator accumulator,
    ValueCodec<V> codec,
    V none,
  ) async => <Group<K, V>>[
    for (Group<K, V?> group in await _query._groups<K, V>(
      _path,
      accumulator,
      _codec,
      codec,
    ))
      Group<K, V>(group.key, group.value ?? none),
  ];
}

/// `{$sum: '$views'}`, or `{$sum: 1}` with no path.
final class _Accumulator {
  const _Accumulator(this.operator, this.path);

  final String operator;
  final String? path;
}

/// What is in `$group`. With no path, all documents are one group.
final class _GroupStage implements BsonWritable {
  const _GroupStage(this._path, this._accumulator);

  final String? _path;
  final _Accumulator _accumulator;

  @override
  void writeFields(BsonWriter writer) {
    _path == null
        ? writer.writeNull('_id')
        : writer.writeString('_id', '\$$_path');
    writer.startDocument('value');
    String? path = _accumulator.path;
    path == null
        ? writer.writeInt(_accumulator.operator, 1)
        : writer.writeString(_accumulator.operator, '\$$path');
    writer.end();
  }
}

/// A stage of an aggregation, eg. `{$match: {...}}`.
final class _Stage implements BsonWritable {
  const _Stage(this._name, this._content);

  final String _name;
  final BsonWritable _content;

  @override
  void writeFields(BsonWriter writer) {
    writer.startDocument(_name);
    _content.writeFields(writer);
    writer.end();
  }
}

final class _GroupCodec<K, V> implements BsonCodec<Group<K, V?>> {
  const _GroupCodec(this._key, this._value);

  final ValueCodec<K> _key;
  final ValueCodec<V> _value;

  static final BsonFields _fields = BsonFields(const <String>['_id', 'value']);

  @override
  Group<K, V?> read(BsonReader reader) {
    K? key;
    V? value;
    while (true) {
      switch (reader.nextField(_fields)) {
        case 0:
          if (!reader.isNull) key = _key.readValue(reader);
        case 1:
          if (!reader.isNull) value = _value.readValue(reader);
        case BsonFields.end:
          return Group<K, V?>(key, value);
      }
    }
  }

  @override
  void write(BsonWriter writer, Group<K, V?> value) =>
      throw UnsupportedError('Only for reading');
}
