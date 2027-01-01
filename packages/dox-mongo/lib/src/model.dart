import 'dart:async';

import 'package:dox_annotation/dox_annotation.dart';
import 'package:dox_mongo/src/codecs.dart';
import 'package:dox_mongo/src/field.dart';
import 'package:dox_mongo/src/json_object.dart';
import 'package:dox_mongo/src/model_not_found_exception.dart';
import 'package:dox_mongo/src/mongo.dart';
import 'package:dox_mongo/src/pagination.dart';
import 'package:dox_mongo_driver/dox_mongo_driver.dart';

part 'aggregate.dart';
part 'query_builder.dart';
part 'where.dart';

/// The base of a model. `dox_mongo_builder` writes a subclass for each
/// `@MongoModel()` class, and the class extends that one.
///
/// ```dart
/// Post post = Post()..title = 'Hello';
/// await post.save();
/// List<Post> posts = await Post().where(PostFields.title, 'Hello').get();
/// ```
///
/// A new object is a model and also a query. Use a new one for each query: the
/// conditions stay in it.
abstract class Model<M extends Model<M>> extends QueryBuilder<M>
    implements JsonWritable {
  /// The `_id` of the document. `save()` makes one when it is null.
  ObjectId? id;

  /// Set by the first `save()`.
  DateTime? createdAt;

  /// Set by each `save()` and `update()` that changes something.
  DateTime? updatedAt;

  /// The fields as they are in the database. Null: not there yet.
  SavedValues? _saved;

  static const String _createdAt = 'created_at';
  static const String _updatedAt = 'updated_at';

  // ---- what the generated class has ----

  /// For the generated code: the values of now, to compare them later.
  SavedValues $snapshot();

  /// For the generated code: adds the fields that are not as in [saved].
  void $compare(covariant SavedValues saved, UpdateChanges<M> changes);

  /// For the generated code: takes the fields [names] of [row], or all.
  void $copyFrom(
    M row,
    covariant SavedValues saved,
    covariant SavedValues rowSaved,
    Set<String>? names,
  );

  /// For the generated code: this object is as in the database.
  void $markSaved() => _saved = $snapshot();

  // ---- save ----

  /// True when the document is in the database: a query read it, or `save()`
  /// wrote it. To ask the database, see [hasRows].
  bool get exists => _saved != null;

  /// Inserts a new model. For one that [exists], it updates only the fields
  /// that changed, and sends nothing when there are none.
  ///
  /// It runs the hooks, eg. [onSaving] and [onCreating]. False: a hook stopped
  /// it with a [CancelModelEvent].
  Future<bool> save() async {
    bool isNew = !exists;
    try {
      await onSaving();
      await (isNew ? onCreating() : onUpdating());
    } on CancelModelEvent {
      return false;
    }
    await saveQuietly();
    await (isNew ? onCreated() : onUpdated());
    await onSaved();
    return true;
  }

  /// [save] with no hooks.
  Future<void> saveQuietly() => exists ? _update() : _insert();

  Future<void> _insert() async {
    _prepareInsert(_now());
    // the object can change before the answer comes
    SavedValues values = $snapshot();
    await _collection.insertOne(this as M);
    _saved = values;
  }

  void _prepareInsert(DateTime now) {
    id ??= ObjectId();
    if (!$timestamps) return;
    createdAt ??= now;
    updatedAt ??= now;
  }

  Future<void> _update() async {
    UpdateChanges<M> changes = _changes();
    if (changes.isEmpty) return;
    DateTime? old = updatedAt;
    bool isStamped = $timestamps && !changes.has(_updatedAt);
    if (isStamped) {
      updatedAt = _now();
      changes.changes.add(_updatedAtField<M>().set(updatedAt!));
    }
    SavedValues values = $snapshot();
    try {
      await _collection.updateOne(_idFilter(), changes);
    } on Object {
      // the next save() then sets a new time
      if (isStamped) updatedAt = old;
      rethrow;
    }
    _saved = values;
  }

  UpdateChanges<M> _changes() {
    UpdateChanges<M> changes = UpdateChanges<M>();
    SavedValues? saved = _saved;
    if (saved != null) $compare(saved, changes);
    return changes;
  }

  /// True when [save] has something to write.
  bool isDirty() => !exists || !_changes().isEmpty;

  /// Inserts all [models] in as few commands as possible. It sets their [id]
  /// and times, and runs no hooks.
  ///
  /// The first error ends it: the models before it are in the database, see
  /// [MongoBulkException] and [MongoWriteException].
  Future<void> insertMany(List<M> models) async {
    if (models.isEmpty) return;
    DateTime now = _now();
    for (M model in models) {
      model._prepareInsert(now);
    }
    List<SavedValues> values = <SavedValues>[
      for (M model in models) model.$snapshot(),
    ];
    await _collection.insertMany(models);
    for (int i = 0; i < models.length; i++) {
      models[i]._saved = values[i];
    }
  }

  // ---- this document ----

  _Filter _idFilter() => _Filter(<_Condition>[_IdCondition(id!)]);

  /// With an [id], it deletes this document, and runs [onDeleting] and
  /// [onDeleted]. Else it deletes what the conditions find, with no hooks.
  ///
  /// It gives how many documents it deleted. For a model with
  /// `softDelete: true`, it only sets `deleted_at`.
  @override
  Future<int> delete() => id == null
      ? super.delete()
      : _deleteThis(isForced: this is! SoftDeletes<M>);

  /// [delete] that also removes a document of a model with `softDelete: true`.
  @override
  Future<int> forceDelete() =>
      id == null ? super.forceDelete() : _deleteThis(isForced: true);

  Future<int> _deleteThis({required bool isForced}) async {
    try {
      await onDeleting();
    } on CancelModelEvent {
      return 0;
    }
    int count;
    if (isForced) {
      count = (await _collection.deleteOne(_idFilter())).deletedCount;
      // so save() makes the document again
      _saved = null;
    } else {
      count = await _change(_softDelete(_now()));
    }
    await onDeleted();
    return count;
  }

  /// With an [id], it brings back this document. Else all that the conditions
  /// find. Only for a model with `softDelete: true`.
  @override
  Future<int> restore() {
    if (id == null) return super.restore();
    return _change(_restore());
  }

  /// With an [id], it changes this document in the database, and the same
  /// fields of this object. Else it changes what the conditions find.
  ///
  /// It runs no hooks. See [QueryBuilder.update].
  @override
  Future<int> update(List<Change<M>> changes, {bool upsert = false}) {
    if (id == null) return super.update(changes, upsert: upsert);
    if (upsert) {
      throw ArgumentError.value(upsert, 'upsert', 'Only for a query, not here');
    }
    return _change(_stamped(changes));
  }

  Future<int> _change(UpdateChanges<M> changes) async {
    if (changes.isEmpty) return 0;
    M? row = await _collection.findOneAndUpdate(
      _idFilter(),
      changes,
      returnNew: true,
    );
    if (row == null) return 0;
    _take(row, changes.names);
    return 1;
  }

  void _take(M row, Set<String>? names) {
    SavedValues rowSaved = row._saved!;
    SavedValues? saved = _saved;
    if (saved == null) {
      // an object with only an id: it is not as in the database
      saved = $snapshot();
      if (names == null) _saved = saved;
    }
    $copyFrom(row, saved, rowSaved, names);
  }

  /// Reads all fields again. Changes that are not saved are lost.
  ///
  /// Throws a [ModelNotFoundException] when the document is gone.
  Future<M> refresh() async {
    ObjectId? id = this.id;
    if (id == null) throw StateError('refresh() needs a model with an id');
    M? row = await _collection.findOne(_idFilter());
    if (row == null) throw ModelNotFoundException($collection, id: '$id');
    _take(row, null);
    return this as M;
  }

  // ---- indexes ----

  /// The indexes of the collection, for [createIndexes].
  ///
  /// ```dart
  /// @override
  /// List<ModelIndex<Post>> get indexes => <ModelIndex<Post>>[
  ///   ModelIndex<Post>(<IndexKey<Post>>[PostFields.slug.asc()], unique: true),
  /// ];
  /// ```
  List<ModelIndex<M>> get indexes => const <Never>[];

  /// Makes the [indexes] on the server, and gives their names. One that is
  /// there stays.
  ///
  /// Call it one time for each release, eg. in a command, and not in each
  /// isolate: on a big collection it takes time. It does not drop indexes.
  Future<List<String>> createIndexes() async {
    List<ModelIndex<M>> indexes = this.indexes;
    if (indexes.isEmpty) return <String>[];
    return _collection.createIndexes(<MongoIndex>[
      for (ModelIndex<M> index in indexes) index._toMongo(),
    ]);
  }

  // ---- hooks ----

  // A hook before the write can throw a CancelModelEvent to stop it.
  FutureOr<void> onSaving() {}
  FutureOr<void> onSaved() {}
  FutureOr<void> onCreating() {}
  FutureOr<void> onCreated() {}
  FutureOr<void> onUpdating() {}
  FutureOr<void> onUpdated() {}
  FutureOr<void> onDeleting() {}
  FutureOr<void> onDeleted() {}

  // ---- json ----

  /// For `jsonEncode()`. A Dox response uses [writeJson], which makes no maps.
  JsonObject toJson() => JsonObject.of(this);
}

/// For the generated code: the values of a model as they are in the database.
abstract class SavedValues {
  const SavedValues();
}

/// Throw it in `onSaving()`, `onCreating()`, `onUpdating()` or `onDeleting()`
/// to stop the write. `save()` then gives false, and `delete()` 0.
final class CancelModelEvent implements Exception {
  const CancelModelEvent([this.message]);

  final String? message;

  @override
  String toString() => 'CancelModelEvent: ${message ?? ''}';
}

/// What a model with `softDelete: true` has.
mixin SoftDeletes<M extends Model<M>> on Model<M> {
  static const String _deletedAt = 'deleted_at';

  /// When `delete()` ran. Null: it is not deleted.
  DateTime? deletedAt;

  bool trashed() => deletedAt != null;
}

/// An index of a model. See [Model.indexes].
final class ModelIndex<M extends Model<M>> {
  const ModelIndex(
    this.keys, {
    this.name,
    this.unique = false,
    this.expireAfter,
    this.where,
  });

  /// The fields, in their order. Two or more make a compound index.
  final List<IndexKey<M>> keys;

  /// The default comes from the [keys], eg. `slug_1`.
  final String? name;

  /// No two documents can have the same values.
  final bool unique;

  /// The server deletes a document this long after the time in the field. Only
  /// for one key with a `DateTime`.
  final Duration? expireAfter;

  /// Only the documents that these conditions find are in the index, eg.
  /// `Post().where(PostFields.status, Status.live)`. The server takes only some
  /// conditions here: equal, greater and less.
  final QueryBuilder<M>? where;

  MongoIndex _toMongo() {
    _Clause? where = this.where?._where;
    return MongoIndex(
      IndexKey.documentOf(keys),
      name: name,
      unique: unique,
      expireAfter: expireAfter,
      partialFilter: where == null ? null : _Filter(<_Condition>[where]),
    );
  }
}

/// With the precision of the database.
DateTime _now() => DateTime.fromMillisecondsSinceEpoch(
  DateTime.now().millisecondsSinceEpoch,
  isUtc: true,
);

ModelField<M, DateTime> _updatedAtField<M>() =>
    ModelField<M, DateTime>(Model._updatedAt, const DateTimeCodec());
