part of 'model.dart';

enum _Trash { without, with_, only }

/// What a query has. A model that was read has none, so it stays small.
final class _QueryState {
  final _Clause where = _Clause();

  /// The path, and 1 or -1.
  List<(String, int)>? order;

  /// Null: no limit.
  int? limit;
  int offset = 0;
  _Trash trash = _Trash.without;
  String connection = Mongo.defaultName;
}

/// The queries of the model [M]. `Post()` is one.
abstract class QueryBuilder<M extends Model<M>>
    with Wheres<M, QueryBuilder<M>> {
  _QueryState? _lazyState;
  _QueryState get _state => _lazyState ??= _QueryState();

  // ---- what the generated class has ----

  /// For the generated code: the name of the collection.
  String get $collection;

  /// For the generated code.
  BsonCodec<M> get $codec;

  /// For the generated code: the model has `created_at` and `updated_at`.
  bool get $timestamps;

  // ---- the collection ----

  @override
  QueryBuilder<M> get _self => this;

  bool get _isSoft => this is SoftDeletes<M>;

  @override
  QueryBuilder<M> _add(_Condition condition, {required bool isOr}) {
    QueryBuilder<M> query = _self;
    query._state.where.add(condition, isOr: isOr);
    return query;
  }

  MongoCollection<R> _collectionOf<R>(BsonCodec<R> codec) =>
      Mongo.database(_connection).collection($collection).withCodec<R>(codec);

  MongoCollection<M> get _collection => _collectionOf<M>(
    _connection == Mongo.defaultName
        ? $codec
        : _ConnectionCodec<M>($codec, _connection),
  );

  /// All commands of the models go through here, or through
  /// [TransactionRun.rows] for a [cursor]. [command] gets the session of the
  /// transaction that this code runs in, or null.
  Future<R> _send<R>(Future<R> Function(MongoSession? session) command) {
    TransactionRun? run = _run;
    return run == null ? command(null) : run.inTurn<R>(command);
  }

  TransactionRun? get _run => TransactionRun.of(_connection);

  String get _connection => _lazyState?.connection ?? Mongo.defaultName;

  /// The same as [withConnection], and makes no state when it changes nothing.
  void _useConnection(String name) {
    if (name != _connection) _state.connection = name;
  }

  /// Uses the connection with this [MongoConfig.name]. The models that the
  /// query reads use it too.
  ///
  /// ```dart
  /// Post post = Post()..withConnection('archive');
  /// await post.save();
  /// ```
  ///
  /// It stays on a model, also on one that was read: its next `save()` goes to
  /// this connection. To only look there, use a new `Post()`.
  QueryBuilder<M> withConnection(String name) {
    _state.connection = name;
    return this;
  }

  // ---- filter ----

  /// The conditions of the app. Null: none.
  _Clause? get _where {
    _Clause? where = _lazyState?.where;
    if (where == null || where.isEmpty) return null;
    // in a transaction the command can wait, and the query can change
    return _run == null ? where : where.copy();
  }

  /// The conditions, and that of the soft deletes. [trash] comes before the
  /// setting of the query.
  _Filter _filter({_Condition? first, _Trash? trash}) {
    _QueryState? state = _lazyState;
    return _Filter(<_Condition>[
      ?first,
      ?_where,
      if (_isSoft)
        ...switch (trash ?? state?.trash ?? _Trash.without) {
          _Trash.without => const <_Condition>[
            _Null(SoftDeletes._deletedAt, r'$eq'),
          ],
          _Trash.only => const <_Condition>[
            _Null(SoftDeletes._deletedAt, r'$ne'),
          ],
          _Trash.with_ => const <_Condition>[],
        },
    ]);
  }

  /// Also finds soft deleted documents.
  QueryBuilder<M> withTrash() {
    QueryBuilder<M> query = _self;
    query._state.trash = _Trash.with_;
    return query;
  }

  /// Finds only soft deleted documents.
  QueryBuilder<M> onlyTrashed() {
    _softOnly('onlyTrashed');
    QueryBuilder<M> query = _self;
    query._state.trash = _Trash.only;
    return query;
  }

  // ---- order and limit ----

  /// Sorts by [field]: `asc` or `desc`. The next call sorts documents that have
  /// the same value.
  QueryBuilder<M> orderBy<V>(
    ModelField<M, V> field, [
    String direction = 'asc',
  ]) {
    int order = switch (direction.toLowerCase()) {
      'asc' => 1,
      'desc' => -1,
      _ => throw ArgumentError.value(
        direction,
        'direction',
        'Must be asc or desc',
      ),
    };
    QueryBuilder<M> query = _self;
    List<(String, int)> all = query._state.order ??= <(String, int)>[];
    // a second order of the same field changes nothing, and is no valid BSON
    for ((String, int) other in all) {
      if (other.$1 == field.$path) return query;
    }
    all.add((field.$path, order));
    return query;
  }

  QueryBuilder<M> orderByDesc<V>(ModelField<M, V> field) =>
      orderBy(field, 'desc');

  /// At most [count] documents. 0 gives none.
  QueryBuilder<M> limit(int count) {
    QueryBuilder<M> query = _self;
    query._state.limit = RangeError.checkNotNegative(count, 'count');
    return query;
  }

  /// Leaves out the first [count] documents.
  QueryBuilder<M> offset(int count) {
    QueryBuilder<M> query = _self;
    query._state.offset = RangeError.checkNotNegative(count, 'count');
    return query;
  }

  _Sort? get _sort {
    List<(String, int)>? order = _lazyState?.order;
    return order == null ? null : _Sort(order.toList());
  }

  // ---- read ----

  MongoCursor<R> _cursor<R>(
    MongoCollection<R> collection, {
    BsonWritable? projection,
    int batchSize = 0,
    int? limit,
    int? offset,
  }) => collection.find(
    _filter(),
    projection: projection,
    sort: _sort,
    skip: offset ?? _lazyState?.offset ?? 0,
    limit: limit ?? _lazyState?.limit ?? 0,
    batchSize: batchSize,
    session: _run?.session,
  );

  Future<List<R>> _toList<R>(MongoCursor<R> rows) =>
      _send((MongoSession? _) => rows.toList());

  /// A limit of 0. The server would read it as "no limit", so nothing is sent.
  bool get _isNone => _lazyState?.limit == 0;

  /// All documents that the query finds.
  Future<List<M>> get() async =>
      _isNone ? <M>[] : await _toList(_cursor<M>(_collection));

  /// Like [get], but the rows are an `@Embedded()` class with only some of the
  /// fields. The server sends only those.
  ///
  /// ```dart
  /// List<PostTitle> titles = await Post().getAs(const PostTitleCodec());
  /// ```
  ///
  /// To return the rows as JSON, see [EmbeddedCodec.jsonList].
  Future<List<R>> getAs<R>(EmbeddedCodec<R> codec) async => _isNone
      ? <R>[]
      : await _toList(
          _cursor<R>(
            _collectionOf<R>(codec),
            projection: _Projection(codec.fields),
          ),
        );

  /// The documents one by one, for a result that is too big for a list. The
  /// server sends [chunkSize] at a time.
  ///
  /// ```dart
  /// await for (Post post in Post().cursor()) { ... }
  /// ```
  Stream<M> cursor({int chunkSize = 1000}) {
    if (_isNone) return Stream<M>.empty();
    TransactionRun? run = _run;
    Stream<M> rows = _cursor<M>(_collection, batchSize: chunkSize);
    return run == null ? rows : run.rows(rows);
  }

  /// The changes of all documents of this model, as they happen. It needs a
  /// replica set.
  ///
  /// ```dart
  /// await for (MongoChange<Post> change in Post().watch()) {
  ///   print('${change.operationType.name} ${change.id}');
  /// }
  /// ```
  ///
  /// It goes on by itself when the connection breaks or the primary changes. To
  /// go on after a restart of the app, give the [MongoChangeStream.resumeToken]
  /// of the last stream as [startAfter].
  ///
  /// An update has the whole document too, as it is when the server sends the
  /// event. For others, set [fullDocument]: null gives only the fields that
  /// changed. A delete has only the [ModelChange.id]. A soft delete is an update.
  ///
  /// It has no conditions: a deleted document has no fields to compare. Look at
  /// each event, or use `Mongo.database().collection('posts').watch()` with a
  /// pipeline.
  MongoChangeStream<M> watch({
    MongoFullDocument? fullDocument = MongoFullDocument.updateLookup,
    MongoFullDocumentBeforeChange? fullDocumentBeforeChange,
    BsonDocument? startAfter,
    MongoCancelToken? cancelToken,
  }) {
    if (_run != null) {
      throw StateError('watch() can not run in Mongo.transaction()');
    }
    _QueryState? state = _lazyState;
    if (state != null &&
        (!state.where.isEmpty ||
            state.order != null ||
            state.limit != null ||
            state.offset != 0 ||
            state.trash != _Trash.without)) {
      throw StateError(
        'watch() can not have conditions, an order or a limit: look at each '
        'event',
      );
    }
    return _collection.watch(
      fullDocument: fullDocument,
      fullDocumentBeforeChange: fullDocumentBeforeChange,
      startAfter: startAfter,
      cancelToken: cancelToken,
    );
  }

  Future<M?> _first(_Filter filter) {
    _Sort? sort = _sort;
    int offset = _lazyState?.offset ?? 0;
    return _send(
      (MongoSession? session) => _collection.findOne(
        filter,
        sort: sort,
        skip: offset,
        session: session,
      ),
    );
  }

  /// The first document that the query finds, or null.
  Future<M?> getFirst() => _first(_filter());

  /// [getFirst], with a [ModelNotFoundException] for none: a 404 in a Dox app.
  Future<M> firstOrFail() async =>
      await getFirst() ?? (throw ModelNotFoundException($collection));

  /// The document with this [id], or null.
  Future<M?> find(ObjectId id) => _first(_filter(first: _IdCondition(id)));

  /// [find] with the hex text of an id, eg. from a route. Null also for a text
  /// that is not an id.
  ///
  /// ```dart
  /// Route.bind<Post>('post', (String id) => Post().findByHex(id));
  /// ```
  Future<M?> findByHex(String id) async {
    ObjectId? parsed = ObjectId.tryParse(id);
    return parsed == null ? null : find(parsed);
  }

  /// [find], with a [ModelNotFoundException] for none: a 404 in a Dox app.
  Future<M> findOrFail(ObjectId id) async =>
      await find(id) ?? (throw ModelNotFoundException($collection, id: '$id'));

  /// One page, and how many documents there are. [currentPage] starts at 1, and
  /// a smaller one is 1. [perPage] must be 1 or more.
  Future<Pagination<M>> paginate({
    required int currentPage,
    required int perPage,
  }) async {
    if (perPage < 1) {
      throw ArgumentError.value(perPage, 'perPage', 'Must be 1 or more');
    }
    int page = currentPage < 1 ? 1 : currentPage;
    // no collection has so many documents, and the product can not overflow
    int before = page - 1 > _maxOffset ~/ perPage
        ? _maxOffset
        : (page - 1) * perPage;
    List<M> data;
    int total;
    try {
      (data, total) = await (
        _toList(_cursor<M>(_collection, limit: perPage, offset: before)),
        count(),
      ).wait;
    } on ParallelWaitError<(List<M>?, int?), (AsyncError?, AsyncError?)> catch (
      e
    ) {
      AsyncError error = e.errors.$1 ?? e.errors.$2!;
      Error.throwWithStackTrace(error.error, error.stackTrace);
    }
    return Pagination<M>(
      total: total,
      perPage: perPage,
      lastPage: (total / perPage).ceil(),
      currentPage: page,
      data: data,
    );
  }

  static const int _maxOffset = 1 << 53;

  // ---- write ----

  /// A write of a query needs a condition, so that a mistake does not change
  /// the whole collection.
  void _checkWrite(String method, {bool hasId = false}) {
    _QueryState? state = _lazyState;
    if (!hasId && (state == null || state.where.isEmpty)) {
      throw StateError(
        '$method() needs a condition, or a model with an id. For all '
        'documents, use whereRaw(BsonDocument())',
      );
    }
    if (state != null && (state.limit != null || state.offset != 0)) {
      throw StateError('$method() can not have a limit() or an offset()');
    }
  }

  void _softOnly(String method) {
    if (!_isSoft) {
      throw StateError('$method() needs @MongoModel(softDelete: true)');
    }
  }

  /// Changes all documents that the query finds, and gives how many changed.
  /// It also sets `updated_at`.
  ///
  /// ```dart
  /// await Post()
  ///     .where(PostFields.status, Status.live)
  ///     .update(<Change<Post>>[PostFields.views.increment()]);
  /// ```
  ///
  /// [upsert]: when it finds none, it makes one document from the changes and
  /// the conditions with [Wheres.where], and gives 1. It has only those fields,
  /// without the defaults of the class.
  Future<int> update(List<Change<M>> changes, {bool upsert = false}) async {
    _checkWrite('update');
    if (changes.isEmpty) return 0;
    UpdateChanges<M> all = _stamped(changes);
    if (upsert && $timestamps && !all.has(Model._createdAt)) {
      all.onInsert.add(
        ModelField<M, DateTime>(
          Model._createdAt,
          const DateTimeCodec(),
        ).set(_now()),
      );
    }
    return _updateAll(all, upsert: upsert);
  }

  UpdateChanges<M> _stamped(List<Change<M>> changes) {
    UpdateChanges<M> all = UpdateChanges<M>()..changes.addAll(changes);
    if ($timestamps && changes.isNotEmpty && !all.has(Model._updatedAt)) {
      all.changes.add(_updatedAtField<M>().set(_now()));
    }
    return all;
  }

  Future<int> _updateAll(
    UpdateChanges<M> changes, {
    bool upsert = false,
    _Trash? trash,
  }) async {
    _Filter filter = _filter(trash: trash);
    MongoUpdateResult result = await _send(
      (MongoSession? session) => _collection.updateMany(
        filter,
        changes,
        upsert: upsert,
        session: session,
      ),
    );
    return result.upsertedId == null ? result.modifiedCount : 1;
  }

  ModelField<M, DateTime> get _deletedAtField =>
      ModelField<M, DateTime>(SoftDeletes._deletedAt, const DateTimeCodec());

  UpdateChanges<M> _softDelete(DateTime now) =>
      _stamped(<Change<M>>[_deletedAtField.set(now)]);

  UpdateChanges<M> _restore() {
    _softOnly('restore');
    return _stamped(<Change<M>>[_deletedAtField.unset()]);
  }

  /// Deletes all documents that the query finds, and gives how many. For a
  /// model with `softDelete: true`, it only sets `deleted_at`.
  ///
  /// It needs a condition. For all documents, use `whereRaw(BsonDocument())`.
  Future<int> delete() async {
    if (!_isSoft) return forceDelete();
    _checkWrite('delete');
    return _updateAll(_softDelete(_now()));
  }

  /// [delete] that also removes documents of a model with `softDelete: true`,
  /// and those that are soft deleted already. For only these, add
  /// [onlyTrashed].
  Future<int> forceDelete() async {
    _checkWrite('forceDelete');
    bool isOnly = _state.trash == _Trash.only;
    _Filter filter = _filter(trash: isOnly ? _Trash.only : _Trash.with_);
    MongoDeleteResult result = await _send(
      (MongoSession? session) =>
          _collection.deleteMany(filter, session: session),
    );
    return result.deletedCount;
  }

  /// Brings back the soft deleted documents that the query finds, and gives how
  /// many.
  Future<int> restore() async {
    UpdateChanges<M> changes = _restore();
    _checkWrite('restore');
    return _updateAll(changes, trash: _Trash.only);
  }

  // ---- count and the others ----

  /// How many documents the conditions find. [limit] and [offset] do not count.
  Future<int> count() {
    _Filter filter = _filter();
    return _send(
      (MongoSession? session) =>
          _collection.countDocuments(filter, session: session),
    );
  }

  /// True when the query finds a document.
  Future<bool> hasRows() async {
    _Filter filter = _filter();
    BsonDocument? row = await _send(
      (MongoSession? session) =>
          _collectionOf<BsonDocument>(const BsonDocumentCodec()).findOne(
            filter,
            projection: const _Projection(<String>['_id']),
            session: session,
          ),
    );
    return row != null;
  }

  Future<bool> hasNoRows() async => !await hasRows();

  /// The path for a calculation. Each document must have one value there, and
  /// the server gives a list for a path through a list.
  static String _pathOf<M, V>(ReadField<M, V> field) {
    if (!field.$isInList) return field.$path;
    throw ArgumentError(
      'The field "${field.$path}" is in the items of a list, so a document has '
      r'many values. Use aggregate() with a $unwind stage for the list',
    );
  }

  /// The sum of [field]. Null when there are no documents.
  Future<V?> sum<V extends num>(ReadField<M, V> field) =>
      _total<V>(_Accumulator(r'$sum', _pathOf(field)), field.$codec);

  /// The average of [field]. Null when no document has it.
  Future<double?> avg<V extends num>(ReadField<M, V> field) => _total<double>(
    _Accumulator(r'$avg', _pathOf(field)),
    const DoubleCodec(),
  );

  /// The smallest value of [field]. Null when no document has it.
  Future<V?> min<V>(ReadField<M, V> field) =>
      _total<V>(_Accumulator(r'$min', _pathOf(field)), field.$codec);

  /// The biggest value of [field]. Null when no document has it.
  Future<V?> max<V>(ReadField<M, V> field) =>
      _total<V>(_Accumulator(r'$max', _pathOf(field)), field.$codec);

  Future<V?> _total<V>(_Accumulator accumulator, ValueCodec<V> codec) async {
    List<Group<String, V?>> rows = await _groups<String, V>(
      null,
      accumulator,
      const StringCodec(),
      codec,
    );
    return rows.isEmpty ? null : rows.first.value;
  }

  Future<List<Group<K, V?>>> _groups<K, V>(
    String? path,
    _Accumulator accumulator,
    ValueCodec<K> key,
    ValueCodec<V> value,
  ) => _toList(
    _collectionOf<Group<K, V?>>(_GroupCodec<K, V>(key, value))
        .aggregate(<BsonWritable>[
          _Stage(r'$match', _filter()),
          _Stage(r'$group', _GroupStage(path, accumulator)),
          if (path != null)
            const _Stage(r'$sort', _Sort(<(String, int)>[('_id', 1)])),
        ], session: _run?.session),
  );

  /// One result for each value of [field], in the order of the values.
  ///
  /// ```dart
  /// List<Group<Status, int>> counts =
  ///     await Post().groupBy(PostFields.status).count();
  /// ```
  GroupedQuery<M, K> groupBy<K>(ReadField<M, K> field) =>
      GroupedQuery<M, K>._(this, _pathOf(field), field.$codec);

  /// Runs the [stages] of an aggregation on the documents that the query finds,
  /// in its order and with its limit. [codec] reads the rows:
  /// `const BsonDocumentCodec()`, the codec of an `@Embedded()` class, or that
  /// of a model when the rows are whole documents of it.
  ///
  /// A stage is raw BSON: never put data of a request in it that is more than a
  /// text or a number.
  Future<List<R>> aggregate<R>(
    List<BsonDocument> stages,
    BsonCodec<R> codec,
  ) async {
    if (_isNone) return <R>[];
    _QueryState? state = _lazyState;
    _Filter filter = _filter();
    _Sort? sort = _sort;
    int? limit = state?.limit;
    List<R> rows = await _toList(
      _collectionOf<R>(codec).aggregate(<BsonWritable>[
        // some stages must be the first one
        if (filter._conditions.isNotEmpty) _Stage(r'$match', filter),
        if (sort != null) _Stage(r'$sort', sort),
        if (state != null && state.offset != 0)
          BsonDocument()..setInt(r'$skip', state.offset),
        if (limit != null) BsonDocument()..setInt(r'$limit', limit),
        ...stages,
      ], session: _run?.session),
    );
    if (_connection != Mongo.defaultName) {
      for (R row in rows) {
        if (row is QueryBuilder) row._useConnection(_connection);
      }
    }
    return rows;
  }
}

/// What an event of [QueryBuilder.watch] has more.
extension ModelChange<M extends Model<M>> on MongoChange<M> {
  /// The id of the document, also of a deleted one. Null for an event of the
  /// whole collection, eg. a drop.
  ObjectId? get id => documentKey?.getObjectIdOrNull('_id');
}

/// The query that `where()` and the others of a model with an id start.
///
/// `update()`, `delete()`, `forceDelete()` and `restore()` are for the document
/// of the model, and the object changes too. All reads are for the whole
/// collection, as in dox_orm.
final class _ModelQuery<M extends Model<M>> extends QueryBuilder<M> {
  _ModelQuery(this._model) {
    _useConnection(_model._connection);
  }

  final Model<M> _model;

  @override
  String get $collection => _model.$collection;

  @override
  BsonCodec<M> get $codec => _model.$codec;

  @override
  bool get $timestamps => _model.$timestamps;

  @override
  bool get _isSoft => _model._isSoft;

  /// Never null: with no id, the write would be for all that the conditions
  /// find.
  ObjectId get _id =>
      _model._checkId() ??
      (throw StateError('The model of this query has no id any more'));

  /// The document of the model, when it matches the conditions.
  List<_Condition> get _conditions {
    return <_Condition>[
      ?_where,
      if (_lazyState?.trash == _Trash.only)
        const _Null(SoftDeletes._deletedAt, r'$ne'),
    ];
  }

  @override
  Future<int> update(List<Change<M>> changes, {bool upsert = false}) async {
    ObjectId id = _id;
    if (upsert) {
      throw ArgumentError.value(upsert, 'upsert', 'Only for a query, not here');
    }
    _checkWrite('update', hasId: true);
    return _change(id, _stamped(changes));
  }

  @override
  Future<int> restore() async {
    ObjectId id = _id;
    _checkWrite('restore', hasId: true);
    return _change(id, _restore());
  }

  @override
  Future<int> delete() async => _deleteThis(_id, isForced: !_isSoft);

  @override
  Future<int> forceDelete() async => _deleteThis(_id, isForced: true);

  Future<int> _deleteThis(ObjectId id, {required bool isForced}) async {
    _checkWrite('delete', hasId: true);
    try {
      await _model.onDeleting();
    } on CancelModelEvent {
      return 0;
    }
    List<_Condition> conditions = _conditions;
    int count;
    if (isForced) {
      _model._remember(_run);
      MongoDeleteResult result = await _send(
        (MongoSession? session) => _collection.deleteOne(
          _Filter(<_Condition>[_IdCondition(id), ...conditions]),
          session: session,
        ),
      );
      count = result.deletedCount;
    } else {
      count = await _change(id, _softDelete(_now()));
    }
    // the document can be there, with other values
    if (count == 0 && conditions.isNotEmpty) return 0;
    // so save() makes the document again
    if (isForced) _model._saved = null;
    await _model.onDeleted();
    return count;
  }

  Future<int> _change(ObjectId id, UpdateChanges<M> changes) async {
    if (changes.isEmpty) return 0;
    _Filter filter = _Filter(<_Condition>[_IdCondition(id), ..._conditions]);
    _model._remember(_run);
    M? row = await _send(
      (MongoSession? session) => _collection.findOneAndUpdate(
        filter,
        changes,
        returnNew: true,
        session: session,
      ),
    );
    if (row == null) return 0;
    _model._take(row, changes.names);
    return 1;
  }
}

/// A model of a connection with a name keeps it for `save()`.
final class _ConnectionCodec<M extends Model<M>> implements BsonCodec<M> {
  const _ConnectionCodec(this._codec, this._connection);

  final BsonCodec<M> _codec;
  final String _connection;

  @override
  M read(BsonReader reader) => _codec.read(reader)..withConnection(_connection);

  @override
  void write(BsonWriter writer, M value) => _codec.write(writer, value);
}

final class _Sort implements BsonWritable {
  const _Sort(this._order);

  final List<(String, int)> _order;

  @override
  void writeFields(BsonWriter writer) {
    for ((String, int) field in _order) {
      writer.writeInt(field.$1, field.$2);
    }
  }
}

final class _Projection implements BsonWritable {
  const _Projection(this._names);

  final List<String> _names;

  @override
  void writeFields(BsonWriter writer) {
    for (String name in _names) {
      writer.writeInt(name, 1);
    }
    // the server always sends it, unless we say no
    if (!_names.contains('_id')) writer.writeInt('_id', 0);
  }
}
