part of 'model.dart';

/// How [Wheres.whereOp] compares.
enum Op {
  eq(r'$eq'),

  /// Not equal. It also finds documents with no such field.
  ne(r'$ne'),
  gt(r'$gt'),
  gte(r'$gte'),
  lt(r'$lt'),
  lte(r'$lte');

  const Op(this._name);

  final String _name;
}

/// The conditions of a query.
///
/// Conditions after each other must all be true. `orWhere` starts another
/// choice: `where(a, 1).where(b, 2).orWhere(c, 3)` is "(a and b) or c", as in
/// SQL. Use [whereGroup] for brackets.
///
/// A value is always written as a value. So text or data of a request can not
/// become an operator of MongoDB.
mixin Wheres<M, Q> {
  Q get _self;

  Q _add(_Condition condition, {required bool isOr});

  /// [field] is [value]. For a list field: the whole list is the same.
  Q where<V>(ModelField<M, V> field, V value) => whereOp(field, Op.eq, value);

  Q orWhere<V>(ModelField<M, V> field, V value) =>
      orWhereOp(field, Op.eq, value);

  /// Compares [field] with [value], eg. `whereOp(PostFields.views, Op.gt, 9)`.
  Q whereOp<V>(ModelField<M, V> field, Op op, V value) => _add(
    _Compare<V>(field.$path, op._name, field.$codec, value),
    isOr: false,
  );

  Q orWhereOp<V>(ModelField<M, V> field, Op op, V value) =>
      _add(_Compare<V>(field.$path, op._name, field.$codec, value), isOr: true);

  /// [field] is one of [values]. An empty list finds nothing.
  Q whereIn<V>(ModelField<M, V> field, List<V> values) =>
      _add(_In<V>(field.$path, r'$in', field.$codec, values), isOr: false);

  Q orWhereIn<V>(ModelField<M, V> field, List<V> values) =>
      _add(_In<V>(field.$path, r'$in', field.$codec, values), isOr: true);

  /// [field] is none of [values]. It also finds documents with no such field.
  Q whereNotIn<V>(ModelField<M, V> field, List<V> values) =>
      _add(_In<V>(field.$path, r'$nin', field.$codec, values), isOr: false);

  Q orWhereNotIn<V>(ModelField<M, V> field, List<V> values) =>
      _add(_In<V>(field.$path, r'$nin', field.$codec, values), isOr: true);

  /// [field] is null or missing.
  Q whereNull<V>(ModelField<M, V> field) =>
      _add(_Null(field.$path, r'$eq'), isOr: false);

  Q orWhereNull<V>(ModelField<M, V> field) =>
      _add(_Null(field.$path, r'$eq'), isOr: true);

  /// [field] has a value.
  Q whereNotNull<V>(ModelField<M, V> field) =>
      _add(_Null(field.$path, r'$ne'), isOr: false);

  Q orWhereNotNull<V>(ModelField<M, V> field) =>
      _add(_Null(field.$path, r'$ne'), isOr: true);

  /// The list [field] has the item [value].
  Q whereContains<V>(ModelField<M, List<V>> field, V value) =>
      _add(_contains(field, value), isOr: false);

  Q orWhereContains<V>(ModelField<M, List<V>> field, V value) =>
      _add(_contains(field, value), isOr: true);

  static _Condition _contains<M, V>(ModelField<M, List<V>> field, V value) =>
      _Compare<V>(field.$path, r'$eq', listItemCodec(field.$codec), value);

  /// The conditions of [build] in brackets.
  ///
  /// ```dart
  /// Post().where(PostFields.status, Status.live).whereGroup((
  ///   WhereGroup<Post> group,
  /// ) {
  ///   group.where(PostFields.views, 0).orWhereNull(PostFields.views);
  /// });
  /// ```
  Q whereGroup(void Function(WhereGroup<M> group) build) =>
      _group(build, isOr: false);

  Q orWhereGroup(void Function(WhereGroup<M> group) build) =>
      _group(build, isOr: true);

  Q _group(void Function(WhereGroup<M> group) build, {required bool isOr}) {
    WhereGroup<M> group = WhereGroup<M>._();
    build(group);
    return group._where.isEmpty ? _self : _add(group._where, isOr: isOr);
  }

  /// A filter of MongoDB, for what the other methods can not do, eg. `$regex`
  /// or `$near`. An empty [filter] is true for all documents.
  ///
  /// Here a document in a value can be an operator: never put data of a request
  /// in it that is more than a text or a number.
  Q whereRaw(BsonDocument filter) => _add(_Raw(filter), isOr: false);

  Q orWhereRaw(BsonDocument filter) => _add(_Raw(filter), isOr: true);
}

/// The conditions in one pair of brackets, see [Wheres.whereGroup].
final class WhereGroup<M> with Wheres<M, WhereGroup<M>> {
  WhereGroup._();

  @override
  WhereGroup<M> get _self => this;

  final _Clause _where = _Clause();

  @override
  WhereGroup<M> _add(_Condition condition, {required bool isOr}) {
    _where.add(condition, isOr: isOr);
    return this;
  }
}

/// Writes its fields into the open document.
abstract class _Condition {
  const _Condition();

  void write(BsonWriter writer);
}

final class _Compare<V> extends _Condition {
  const _Compare(this._path, this._operator, this._codec, this._value);

  final String _path;
  final String _operator;
  final ValueCodec<V> _codec;
  final V _value;

  // never {path: value}: a document as value would be read as operators
  @override
  void write(BsonWriter writer) {
    writer.startDocument(_path);
    _codec.writeValue(writer, _operator, _value);
    writer.end();
  }
}

final class _In<V> extends _Condition {
  const _In(this._path, this._operator, this._codec, this._values);

  final String _path;
  final String _operator;
  final ValueCodec<V> _codec;
  final List<V> _values;

  @override
  void write(BsonWriter writer) {
    writer
      ..startDocument(_path)
      ..startArray(_operator);
    for (V value in _values) {
      _codec.writeValue(writer, null, value);
    }
    writer
      ..end()
      ..end();
  }
}

final class _Null extends _Condition {
  const _Null(this._path, this._operator);

  final String _path;
  final String _operator;

  @override
  void write(BsonWriter writer) => writer
    ..startDocument(_path)
    ..writeNull(_operator)
    ..end();
}

final class _Raw extends _Condition {
  const _Raw(this._filter);

  final BsonDocument _filter;

  @override
  void write(BsonWriter writer) => _filter.writeFields(writer);
}

final class _IdCondition extends _Condition {
  const _IdCondition(this._id);

  final ObjectId _id;

  @override
  void write(BsonWriter writer) => writer.writeObjectId('_id', _id);
}

/// Conditions with "and" and "or" between them: "and" comes first.
final class _Clause extends _Condition {
  /// One of these lists must be true, with all its conditions.
  final List<List<_Condition>> _choices = <List<_Condition>>[];

  bool get isEmpty => _choices.isEmpty;

  void add(_Condition condition, {required bool isOr}) {
    isOr || _choices.isEmpty
        ? _choices.add(<_Condition>[condition])
        : _choices.last.add(condition);
  }

  _Clause copy() {
    _Clause copy = _Clause();
    for (List<_Condition> choice in _choices) {
      copy._choices.add(choice.toList());
    }
    return copy;
  }

  @override
  void write(BsonWriter writer) {
    if (_choices.length < 2) {
      if (_choices.isNotEmpty) writeAll(writer, _choices.first);
      return;
    }
    writer.startArray(r'$or');
    for (List<_Condition> choice in _choices) {
      writer.startDocument();
      writeAll(writer, choice);
      writer.end();
    }
    writer.end();
  }

  /// All [conditions] must be true. Two can have the same field, so each one is
  /// a document of its own.
  static void writeAll(BsonWriter writer, List<_Condition> conditions) {
    if (conditions.length == 1) return conditions.first.write(writer);
    writer.startArray(r'$and');
    for (_Condition condition in conditions) {
      writer.startDocument();
      condition.write(writer);
      writer.end();
    }
    writer.end();
  }
}

/// The filter of a command.
final class _Filter implements BsonWritable {
  const _Filter(this._conditions);

  final List<_Condition> _conditions;

  @override
  void writeFields(BsonWriter writer) {
    if (_conditions.isNotEmpty) _Clause.writeAll(writer, _conditions);
  }
}
