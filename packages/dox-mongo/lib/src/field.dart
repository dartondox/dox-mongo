import 'package:dox_mongo/src/codecs.dart';
import 'package:dox_mongo_driver/dox_mongo_driver.dart';

/// A field of the model [M] with values of type [V], eg. `PostFields.title`.
///
/// Only a value of exactly this type compiles:
/// `where(PostFields.title, 5)` is an error.
typedef ModelField<M, V> = ModelFieldOf<M, V, V Function(V)>;

/// A field whose values are only read. So [V] can also be a wider type, and
/// `print(await Post().max(PostFields.views))` compiles.
typedef ReadField<M, V> = ModelFieldOf<M, V, Object?>;

/// Use [ModelField]. [I] has [V] in and out of a function: so Dart takes no
/// `ModelField<Post, String>` for a `ModelField<Post, Object>`, and a wrong
/// value does not compile.
// Names with $, because the fields of an embedded document are members of a
// subclass, eg. PostFields.author.name.
class ModelFieldOf<M, V, I> {
  const ModelFieldOf(this.$path, this.$codec, [this.$isInList = false]);

  /// The name in the database, eg. `title` or `author.city`.
  final String $path;
  final ValueCodec<V> $codec;

  /// The path goes through a list, eg. `comments.text`: a document has one value
  /// for each item.
  final bool $isInList;

  /// For the generated code: [$isInList] for the fields below this one.
  bool get $hasItems => $isInList;
}

/// The changes of a field for `update()`, and its order in an index.
extension FieldChanges<M, V> on ModelField<M, V> {
  /// Sets the field to [value].
  ///
  /// For a field of an embedded document, eg. `PostFields.author.city`, the
  /// server makes that document when it is not there. It then has only this
  /// field. When its class needs another one, the next read is an error: set
  /// the whole document, or add a condition that it is there.
  Change<M> set(V value) => _ValueChange<M, V>(r'$set', $path, $codec, value);

  /// Removes the field: the model then has null.
  Change<M> unset() => _Unset<M>($path);

  /// For an index: the smallest value first.
  IndexKey<M> asc() => IndexKey<M>._($path, 1);

  /// For an index: the biggest value first.
  IndexKey<M> desc() => IndexKey<M>._($path, -1);
}

extension IntChanges<M> on ModelField<M, int> {
  /// Adds [amount], which can be negative. The server does it, so two requests
  /// at the same time both count. A missing field starts at 0.
  Change<M> increment([int amount = 1]) =>
      _ValueChange<M, int>(r'$inc', $path, $codec, amount);
}

extension DoubleChanges<M> on ModelField<M, double> {
  /// See [IntChanges.increment].
  Change<M> increment([double amount = 1]) =>
      _ValueChange<M, double>(r'$inc', $path, $codec, amount);
}

extension ListChanges<M, V> on ModelField<M, List<V>> {
  /// Adds [value] at the end of the list. The server does it, so two requests
  /// at the same time both count.
  Change<M> push(V value) =>
      _ItemChange<M, V>(r'$push', $path, listItemCodec($codec), value);

  /// Removes all items that are the same as [value].
  Change<M> pull(V value) =>
      _ItemChange<M, V>(r'$pull', $path, listItemCodec($codec), value);
}

/// The codec of the items of a list field.
ValueCodec<V> listItemCodec<V>(ValueCodec<List<V>> codec) =>
    (codec as ListCodec<V>).item;

/// One change of `update()`, eg. `PostFields.views.set(0)`.
///
/// A value is always written as a value. So text or data of a request can not
/// become an operator of MongoDB.
sealed class Change<M> {
  const Change._(this._operator, this._path);

  final String _operator;
  final String _path;

  void _write(BsonWriter writer);
}

final class _ValueChange<M, V> extends Change<M> {
  const _ValueChange(super._operator, super._path, this._codec, this._value)
    : super._();

  final ValueCodec<V> _codec;
  final V _value;

  @override
  void _write(BsonWriter writer) => _codec.writeValue(writer, _path, _value);
}

final class _Unset<M> extends Change<M> {
  const _Unset(String path) : super._(r'$unset', path);

  @override
  void _write(BsonWriter writer) => writer.writeBool(_path, true);
}

final class _ItemChange<M, V> extends Change<M> {
  const _ItemChange(super._operator, super._path, this._codec, this._value)
    : super._();

  final ValueCodec<V> _codec;
  final V _value;

  // without $each and $eq, the server would read a document as operators
  @override
  void _write(BsonWriter writer) {
    writer.startDocument(_path);
    if (_operator == r'$push') {
      writer.startArray(r'$each');
      _codec.writeValue(writer, null, _value);
      writer.end();
    } else {
      _codec.writeValue(writer, r'$eq', _value);
    }
    writer.end();
  }
}

/// The changes of one update, as the server wants them: one document for each
/// operator.
final class UpdateChanges<M> implements BsonWritable {
  final List<Change<M>> changes = <Change<M>>[];

  /// Only for a document that an upsert makes.
  final List<Change<M>> onInsert = <Change<M>>[];

  bool get isEmpty => changes.isEmpty;

  /// The names of the fields of the model that change, eg. `author` for the
  /// path `author.city`.
  Set<String> get names => <String>{
    for (Change<M> change in changes) change._path.split('.').first,
  };

  bool has(String path) {
    for (Change<M> change in changes) {
      if (change._path == path) return true;
    }
    return false;
  }

  /// For the generated code: adds [field] when its value is not the saved one.
  void check<V>(ModelField<M, V> field, V? now, V? saved) {
    if (now == null) {
      if (saved != null) changes.add(field.unset());
    } else if (saved == null || !field.$codec.isSame(now, saved)) {
      changes.add(field.set(now));
    }
  }

  @override
  void writeFields(BsonWriter writer) {
    List<String> done = <String>[];
    for (Change<M> change in changes) {
      String operator = change._operator;
      if (done.contains(operator)) continue;
      done.add(operator);
      writer.startDocument(operator);
      for (Change<M> other in changes) {
        if (other._operator == operator) other._write(writer);
      }
      writer.end();
    }
    if (onInsert.isEmpty) return;
    writer.startDocument(r'$setOnInsert');
    for (Change<M> change in onInsert) {
      change._write(writer);
    }
    writer.end();
  }
}

/// A field in an index, and its order: `PostFields.createdAt.desc()`.
final class IndexKey<M> {
  const IndexKey._(this._path, this._order);

  final String _path;
  final int _order;

  /// The keys of an index, in their order.
  static BsonDocument documentOf(List<IndexKey<Object?>> keys) {
    BsonDocument document = BsonDocument();
    for (IndexKey<Object?> key in keys) {
      document.setInt(key._path, key._order);
    }
    return document;
  }
}
