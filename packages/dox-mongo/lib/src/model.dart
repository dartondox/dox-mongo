import 'dart:async';

import 'package:dox_annotation/dox_annotation.dart';
import 'package:dox_mongo/src/codecs.dart';
import 'package:dox_mongo/src/field.dart';
import 'package:dox_mongo/src/json_object.dart';
import 'package:dox_mongo/src/model_not_found_exception.dart';
import 'package:dox_mongo/src/mongo.dart';
import 'package:dox_mongo/src/pagination.dart';
import 'package:dox_mongo/src/transaction.dart';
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
/// A new object is a model and also one query. `where()` and the others add to
/// that query, and give it back:
///
/// ```dart
/// Post query = Post();
/// if (isPopular) query.whereOp(PostFields.views, Op.gt, 100);
/// List<Post> posts = await query.get();
/// ```
///
/// An object with an [id] is one document. There, `where()` and the others give
/// a new query each time, and leave nothing in the object. Only
/// `withConnection()` stays: the next `save()` uses it too.
abstract class Model<M extends Model<M>> extends QueryBuilder<M>
    implements JsonWritable {
  ObjectId? _id;

  /// The `_id` of the document. `save()` makes one when it is null, before the
  /// hooks. So it says nothing about the database, see [exists]. For your own
  /// one, set it before `save()`, or set it in a hook.
  ObjectId? get id => _id;

  /// With an id, the object is one document and no query any more: conditions
  /// from before must not count for it.
  set id(ObjectId? value) {
    _id = value;
    if (value != null && _lazyState != null) _dropQuery();
  }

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
  void $markSaved() => _saved = _snapshot();

  SavedValues _snapshot() => $snapshot().._id = id;

  // ---- save ----

  /// True when the document is in the database: a query read it, or `save()`
  /// wrote it. To ask the database, see [hasRows].
  bool get exists => _saved != null;

  /// Inserts a new model. For one that [exists], it updates only the fields
  /// that changed, and sends nothing when there are none.
  ///
  /// It runs the hooks, eg. [onSaving] and [onCreating]. False: a hook stopped
  /// it with a [CancelModelEvent].
  ///
  /// Throws a [ModelNotFoundException] when it has changes, and the document is
  /// gone: a lost write must not look like a good one.
  Future<bool> save() async {
    bool isNew = !exists;
    // now it is a document: a query in a hook adds nothing to the object
    if (isNew) id ??= ObjectId();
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
    _remember(_run);
    _prepareInsert(_now());
    // the object can change before the answer comes
    SavedValues values = _snapshot();
    try {
      await _send(
        (MongoSession? session) =>
            _collection.insertOne(this as M, session: session),
      );
      _saved = values;
    } on MongoWriteException catch (e) {
      // it is there, but the write concern was not reached
      if (e.result.insertedCount > 0) _saved = values;
      rethrow;
    }
  }

  void _prepareInsert(DateTime now) {
    id ??= ObjectId();
    if (!$timestamps) return;
    createdAt ??= now;
    updatedAt ??= now;
  }

  /// The id for a command on this document. Null: this is a query.
  ObjectId? _checkId() {
    SavedValues? saved = _saved;
    if (saved == null) return id;
    if (saved._id == null) {
      throw StateError(
        'This model was read with no _id, so its document is not known',
      );
    }
    if (saved._id != id) {
      throw StateError(
        'The id of a saved model can not change: it was ${saved._id}, and now '
        'it is $id',
      );
    }
    return id;
  }

  Future<void> _update() async {
    _Filter filter = _idFilter(_checkId()!);
    UpdateChanges<M> changes = _changes();
    if (changes.isEmpty) return;
    _remember(_run);
    DateTime? old = updatedAt;
    bool isStamped = $timestamps && !changes.has(_updatedAt);
    if (isStamped) {
      updatedAt = _now();
      changes.changes.add(_updatedAtField<M>().set(updatedAt!));
    }
    SavedValues values = _snapshot();
    try {
      MongoUpdateResult result = await _send(
        (MongoSession? session) =>
            _collection.updateOne(filter, changes, session: session),
      );
      if (result.matchedCount == 0) {
        throw ModelNotFoundException($collection, id: '$id');
      }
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
  /// The first error ends it, see [MongoBulkException] and
  /// [MongoWriteException]. The models before it are in the database, and
  /// [exists] is true for them.
  Future<void> insertMany(List<M> models) async {
    if (models.isEmpty) return;
    // the app can change its list before the answer comes
    models = models.toList();
    DateTime now = _now();
    for (M model in models) {
      model
        .._remember(_run)
        .._prepareInsert(now)
        .._useConnection(_connection);
    }
    List<SavedValues> values = <SavedValues>[
      for (M model in models) model._snapshot(),
    ];
    // they are written in their order
    int stored = 0;
    try {
      await _send(
        (MongoSession? session) =>
            _collection.insertMany(models, session: session),
      );
      stored = models.length;
    } on MongoWriteException catch (e) {
      stored = e.result.insertedCount;
      rethrow;
    } on MongoBulkException catch (e) {
      stored = e.result.insertedCount;
      rethrow;
    } finally {
      for (int i = 0; i < stored; i++) {
        models[i]._saved = values[i];
      }
    }
  }

  // ---- transactions ----

  /// Before a write in the transaction [run]: keeps how the object is now, for
  /// the case that the write does not come into effect.
  void _remember(TransactionRun? run) {
    if (run == null) return;
    run.check();
    // with no fields, it is only a new object of the same class
    M old = $codec.read(BsonReader(BsonDocument().toBytes()));
    SavedValues oldSaved = old._saved!;
    SavedValues? saved = _saved;
    old.$copyFrom(this as M, oldSaved, saved ?? _snapshot(), null);
    saved == null ? old._saved = null : oldSaved._id = saved._id;
    run.onUndo(_ModelUndo<M>(this as M, old));
  }

  /// Sets back [exists] and what the write put into the fields. A value that
  /// the app set itself stays, and [save] sends it again.
  void _putBack(M old) {
    SavedValues? saved = _saved;
    if (saved != null) {
      UpdateChanges<M> written = UpdateChanges<M>();
      old.$compare(saved, written);
      Set<String> names = written.names.difference(_changes().names);
      $copyFrom(old, saved, old._snapshot(), names);
    }
    _saved = old._saved;
  }

  // ---- this document ----

  /// A new object is a query. One that was read or has an [id] is a document.
  bool get _isQuery => _id == null && _saved == null;

  @override
  QueryBuilder<M> get _self => _isQuery ? this : _ModelQuery<M>(this);

  void _dropQuery() {
    String connection = _connection;
    _lazyState = null;
    _useConnection(connection);
  }

  static _Filter _idFilter(ObjectId id) =>
      _Filter(<_Condition>[_IdCondition(id)]);

  /// With an [id], it deletes this document, and runs [onDeleting] and
  /// [onDeleted]. Else it deletes what the conditions find, with no hooks.
  ///
  /// With an [id] and conditions, the document must also match these. Else
  /// nothing changes, [onDeleted] does not run, and the result is 0.
  ///
  /// It gives how many documents it deleted. For a model with
  /// `softDelete: true`, it only sets `deleted_at`.
  @override
  Future<int> delete() =>
      _isQuery ? super.delete() : _ModelQuery<M>(this).delete();

  /// [delete] that also removes a document of a model with `softDelete: true`.
  @override
  Future<int> forceDelete() =>
      _isQuery ? super.forceDelete() : _ModelQuery<M>(this).forceDelete();

  /// With an [id], it brings back this document. Else all that the conditions
  /// find. Only for a model with `softDelete: true`.
  ///
  /// With an [id] and conditions, the document must also match these.
  @override
  Future<int> restore() =>
      _isQuery ? super.restore() : _ModelQuery<M>(this).restore();

  /// With an [id], it changes this document in the database, and the same
  /// fields of this object. Else it changes what the conditions find.
  ///
  /// With an [id] and conditions, the document must also match these. Else
  /// nothing changes, and the result is 0. Use it when another request can
  /// change the document at the same time:
  ///
  /// ```dart
  /// int changed = await post
  ///     .where(PostFields.version, post.version)
  ///     .update(<Change<Post>>[PostFields.version.increment()]);
  /// ```
  ///
  /// It runs no hooks. See [QueryBuilder.update].
  @override
  Future<int> update(List<Change<M>> changes, {bool upsert = false}) => _isQuery
      ? super.update(changes, upsert: upsert)
      : _ModelQuery<M>(this).update(changes, upsert: upsert);

  void _take(M row, Set<String>? names) {
    SavedValues rowSaved = row._saved!;
    SavedValues? saved = _saved;
    if (saved == null) {
      // an object with only an id: it is not as in the database
      saved = _snapshot();
      if (names == null) _saved = saved;
    }
    $copyFrom(row, saved, rowSaved, names);
  }

  /// Reads all fields again. Changes that are not saved are lost.
  ///
  /// Throws a [ModelNotFoundException] when the document is gone.
  Future<M> refresh() async {
    ObjectId? id = _checkId();
    if (id == null) throw StateError('refresh() needs a model with an id');
    _remember(_run);
    M? row = await _send(
      (MongoSession? session) =>
          _collection.findOne(_idFilter(id), session: session),
    );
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
    return _send(
      (MongoSession? session) => _collection.createIndexes(<MongoIndex>[
        for (ModelIndex<M> index in indexes) index._toMongo(),
      ], session: session),
    );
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

final class _ModelUndo<M extends Model<M>> implements ModelUndo {
  const _ModelUndo(this._model, this._old);

  final M _model;

  /// A copy from before the write.
  final M _old;

  @override
  void undo() => _model._putBack(_old);
}

/// For the generated code: the values of a model as they are in the database.
abstract class SavedValues {
  ObjectId? _id;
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
    _QueryState? query = this.where?._state;
    if (query != null &&
        (query.order != null ||
            query.limit != null ||
            query.offset != 0 ||
            query.trash != _Trash.without)) {
      throw ArgumentError('The "where" of an index can have only conditions');
    }
    _Clause? where = query?.where;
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
