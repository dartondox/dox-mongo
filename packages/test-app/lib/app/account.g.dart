// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'account.dart';

// **************************************************************************
// DoxDtoGenerator
// **************************************************************************

// ignore_for_file: type=lint

/// The checks, the converter and the JSON Schema of [TransferDto].
const DtoSchema<TransferDto> $TransferDtoDto = _$TransferDtoDto();

class _$TransferDtoDto extends DtoSchema<TransferDto>
    implements JsonObjectWriter, JsonObjectReader {
  const _$TransferDtoDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>[
    'code',
    'from',
    'to',
  ]);
  static final JsonRun _codeKey = JsonRun('{"code":');
  static final JsonRun _fromKey = JsonRun(',"from":');
  static final JsonRun _toKey = JsonRun(',"to":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => TransferDto;

  @override
  String get name => 'TransferDto';

  @override
  bool get usesRequiredWhen => false;

  @override
  TransferDto? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // code: String
    Object? code = state.string(
      state.read(input, 'code'),
      path,
      'code',
      _messages,
    );
    if (code == null || code is Undefined)
      state.required(path, 'code', _messages);
    // from: String
    Object? from = state.string(
      state.read(input, 'from'),
      path,
      'from',
      _messages,
    );
    if (from == null || from is Undefined)
      state.required(path, 'from', _messages);
    // to: String
    Object? to = state.string(state.read(input, 'to'), path, 'to', _messages);
    if (to == null || to is Undefined) state.required(path, 'to', _messages);
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (state.issues.length != issuesBefore) return null;
    return TransferDto(
      code: code as String,
      from: from as String,
      to: to as String,
    );
  }

  @override
  TransferDto? readObject(JsonBodyReader $reader, DtoState state) {
    String? code;
    String? from;
    String? to;
    int $p = $reader.here;
    int $last = 0;
    inOrder:
    {
      if ($reader.wordAt($p) == 0x203a2265646f6322) {
        $p += 8;
      } else if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a2265646f6322) {
        $p += 7;
      } else {
        break inOrder;
      }
      if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
        code = $reader.textAt($p + 1);
        $p = $reader.to;
      } else {
        $reader.here = $p;
        code = _read0($reader, state);
        $p = $reader.here;
      }
      $last = 1;
      if ($reader.wordAt($p) == 0x3a226d6f7266222c) {
        $p += 8;
      } else if ($reader.wordAt($p) == 0x226d6f726622202c &&
          $reader.wordAt($p + 2) == 0x203a226d6f726622) {
        $p += 10;
      } else {
        break inOrder;
      }
      if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
        from = $reader.textAt($p + 1);
        $p = $reader.to;
      } else {
        $reader.here = $p;
        from = _read1($reader, state);
        $p = $reader.here;
      }
      $last = 2;
      if (($reader.wordAt($p) & 0xffffffffffff) == 0x3a226f74222c) {
        $p += 6;
      } else if ($reader.wordAt($p) == 0x203a226f7422202c) {
        $p += 8;
      } else {
        break inOrder;
      }
      if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
        to = $reader.textAt($p + 1);
        $p = $reader.to;
      } else {
        $reader.here = $p;
        to = _read2($reader, state);
        $p = $reader.here;
      }
      $last = 3;
      if ($reader.byteAt($p) != 0x7d) break inOrder;
      $reader.here = $p + 1;
      return _make($reader, state, code, from, to);
    }
    return _readRest($reader, state, $last, $p, code, from, to);
  }

  /// Reads the other keys, in any order. [$last] is the index
  /// of the key before [$p] plus 1.
  static TransferDto? _readRest(
    JsonBodyReader $reader,
    DtoState state,
    int $last,
    int $p,
    String? code,
    String? from,
    String? to,
  ) {
    _$TransferDtoDraft $o = _$TransferDtoDraft()
      ..code = code
      ..from = from
      ..to = to;
    JsonKeys $keys = _jsonKeys;
    $p = $last == 0 ? $reader.firstAt($p) : $reader.nextAt($p);
    loop:
    while ($p != 0) {
      switch ($keys.after($last)) {
        case 0:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a2265646f6322) {
            int $at = $reader.spaceAt($p + 7);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.code = $reader.textAt($at + 1);
              $p = $reader.to;
              $last = 1;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 1:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a226d6f726622) {
            int $at = $reader.spaceAt($p + 7);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.from = $reader.textAt($at + 1);
              $p = $reader.to;
              $last = 2;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 2:
          if (($reader.wordAt($p) & 0xffffffffff) == 0x3a226f7422) {
            int $at = $reader.spaceAt($p + 5);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.to = $reader.textAt($at + 1);
              $p = $reader.to;
              $last = 3;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
      }
      int $key = $reader.otherKey($keys, $last, $p);
      switch ($key) {
        case 0:
          $o.code = _read0($reader, state);
        case 1:
          $o.from = _read1($reader, state);
        case 2:
          $o.to = _read2($reader, state);
        default:
          $reader.skip();
      }
      if ($key >= 0) $last = $key + 1;
      $p = $reader.nextAt($reader.here);
    }
    return _make($reader, state, $o.code, $o.from, $o.to);
  }

  static String _read0(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? code;
    code = state.string($reader.string(), path, 'code', _messages);
    if (code == null || code is Undefined) $reader.giveUp();

    return code as String;
  }

  static String _read1(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? from;
    from = state.string($reader.string(), path, 'from', _messages);
    if (from == null || from is Undefined) $reader.giveUp();

    return from as String;
  }

  static String _read2(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? to;
    to = state.string($reader.string(), path, 'to', _messages);
    if (to == null || to is Undefined) $reader.giveUp();

    return to as String;
  }

  @pragma('vm:prefer-inline')
  static TransferDto? _make(
    JsonBodyReader $reader,
    DtoState state,
    Object? code,
    Object? from,
    Object? to,
  ) {
    if (code == null) $reader.giveUp();
    if (from == null) $reader.giveUp();
    if (to == null) $reader.giveUp();
    $reader.end();
    return TransferDto(
      code: code as String,
      from: from as String,
      to: to as String,
    );
  }

  @override
  TransferDto fromMap(Map<String, dynamic> map) {
    return TransferDto(
      code: map['code'] as String,
      from: map['from'] as String,
      to: map['to'] as String,
    );
  }

  @override
  Map<String, dynamic> toMap(TransferDto dto) {
    return <String, dynamic>{'code': dto.code, 'from': dto.from, 'to': dto.to};
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeTransferDto(object as TransferDto, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'TransferDto',
      'properties': <String, dynamic>{
        'code': <String, dynamic>{'type': 'string'},
        'from': <String, dynamic>{'type': 'string'},
        'to': <String, dynamic>{'type': 'string'},
      },
      'required': <dynamic>['code', 'from', 'to'],
    };
  }
}

/// Writes the JSON of [TransferDto], as `toMap()` gives it.
void $writeTransferDto(TransferDto dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a2265646f63227b);
    writer.word(at + 8, 0x22);
    at += 9;
    at = writer.putText(at, dto.code);
    writer.word(at, 0x226d6f7266222c22);
    writer.word(at + 8, 0x223a);
    at += 10;
    at = writer.putText(at, dto.from);
    writer.word(at, 0x223a226f74222c22);
    at += 8;
    at = writer.putText(at, dto.to);
    writer.word(at, 0x7d22);
    at += 2;
    writer.end(at);
    return;
  }
  writer.run(_$TransferDtoDto._codeKey);
  writer.string(dto.code);
  writer.run(_$TransferDtoDto._fromKey);
  writer.string(dto.from);
  writer.run(_$TransferDtoDto._toKey);
  writer.string(dto.to);
  writer.run(_$TransferDtoDto._end);
}

/// The values of a [TransferDto] while its JSON is read.
final class _$TransferDtoDraft {
  String? code;
  String? from;
  String? to;
}

// **************************************************************************
// DoxMongoGenerator
// **************************************************************************

// ignore_for_file: type=lint

/// The queries and `save()` of [Account].
abstract class AccountGenerator extends Model<Account> {
  @override
  String get $collection => 'accounts';

  @override
  BsonCodec<Account> get $codec => const AccountCodec();

  @override
  bool get $timestamps => true;

  @override
  SavedValues $snapshot() {
    Account m = this as Account;
    return _$AccountSaved(m.name, m.balance, m.createdAt, m.updatedAt);
  }

  @override
  void $compare(
    covariant _$AccountSaved saved,
    UpdateChanges<Account> changes,
  ) {
    Account m = this as Account;
    changes.check(AccountFields.name, m.name, saved.name);
    changes.check(AccountFields.balance, m.balance, saved.balance);
    changes.check(AccountFields.createdAt, m.createdAt, saved.createdAt);
    changes.check(AccountFields.updatedAt, m.updatedAt, saved.updatedAt);
  }

  @override
  void $copyFrom(
    Account row,
    covariant _$AccountSaved saved,
    covariant _$AccountSaved rowSaved,
    Set<String>? names,
  ) {
    Account m = this as Account;
    if (names == null || names.contains('name')) {
      m.name = row.name;
      saved.name = rowSaved.name;
    }
    if (names == null || names.contains('balance')) {
      m.balance = row.balance;
      saved.balance = rowSaved.balance;
    }
    if (names == null || names.contains('created_at')) {
      m.createdAt = row.createdAt;
      saved.createdAt = rowSaved.createdAt;
    }
    if (names == null || names.contains('updated_at')) {
      m.updatedAt = row.updatedAt;
      saved.updatedAt = rowSaved.updatedAt;
    }
  }

  @override
  void writeJson(JsonWriter writer) {
    Account m = this as Account;
    writer.startObject();
    writer.key('id');
    if (m.id case ObjectId v) {
      const ObjectIdCodec().writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('name');
    writer.string(m.name);
    writer.key('balance');
    writer.integer(m.balance);
    writer.key('created_at');
    writer.dateTime(m.createdAt);
    writer.key('updated_at');
    writer.dateTime(m.updatedAt);
    writer.endObject();
  }
}

/// The values of a [Account] in the database.
final class _$AccountSaved extends SavedValues {
  _$AccountSaved(this.name, this.balance, this.createdAt, this.updatedAt);

  String? name;
  int? balance;
  DateTime? createdAt;
  DateTime? updatedAt;
}

/// Reads and writes [Account] as BSON.
final class AccountCodec implements BsonCodec<Account> {
  const AccountCodec();

  static final BsonFields _names = BsonFields(const <String>[
    '_id',
    'name',
    'balance',
    'created_at',
    'updated_at',
  ]);

  @override
  Account read(BsonReader reader) {
    final BsonFields names = _names;
    final Account m = Account();
    while (true) {
      switch (reader.nextField(names)) {
        case 0:
          if (!reader.isNull) m.id = reader.readObjectId();
        case 1:
          if (!reader.isNull) m.name = reader.readString();
        case 2:
          if (!reader.isNull) m.balance = reader.readInt();
        case 3:
          if (!reader.isNull) m.createdAt = reader.readDateTime();
        case 4:
          if (!reader.isNull) m.updatedAt = reader.readDateTime();

        case BsonFields.end:
          m.$markSaved();
          return m;
      }
    }
  }

  @override
  void write(BsonWriter writer, Account value) {
    if (value.id case ObjectId v) writer.writeObjectId('_id', v);
    if (value.name case String v) writer.writeString('name', v);
    if (value.balance case int v) writer.writeInt('balance', v);
    if (value.createdAt case DateTime v) writer.writeDateTime('created_at', v);
    if (value.updatedAt case DateTime v) writer.writeDateTime('updated_at', v);
  }
}

/// The fields of [Account] for queries, changes and indexes.
abstract final class AccountFields {
  static const ModelField<Account, ObjectId> id = ModelField<Account, ObjectId>(
    '_id',
    const ObjectIdCodec(),
  );
  static const ModelField<Account, String> name = ModelField<Account, String>(
    'name',
    const StringCodec(),
  );
  static const ModelField<Account, int> balance = ModelField<Account, int>(
    'balance',
    const IntCodec(),
  );
  static const ModelField<Account, DateTime> createdAt =
      ModelField<Account, DateTime>('created_at', const DateTimeCodec());
  static const ModelField<Account, DateTime> updatedAt =
      ModelField<Account, DateTime>('updated_at', const DateTimeCodec());
}

/// The queries and `save()` of [Transfer].
abstract class TransferGenerator extends Model<Transfer> {
  @override
  String get $collection => 'transfers';

  @override
  BsonCodec<Transfer> get $codec => const TransferCodec();

  @override
  bool get $timestamps => true;

  @override
  SavedValues $snapshot() {
    Transfer m = this as Transfer;
    return _$TransferSaved(m.code, m.from, m.to, m.createdAt, m.updatedAt);
  }

  @override
  void $compare(
    covariant _$TransferSaved saved,
    UpdateChanges<Transfer> changes,
  ) {
    Transfer m = this as Transfer;
    changes.check(TransferFields.code, m.code, saved.code);
    changes.check(TransferFields.from, m.from, saved.from);
    changes.check(TransferFields.to, m.to, saved.to);
    changes.check(TransferFields.createdAt, m.createdAt, saved.createdAt);
    changes.check(TransferFields.updatedAt, m.updatedAt, saved.updatedAt);
  }

  @override
  void $copyFrom(
    Transfer row,
    covariant _$TransferSaved saved,
    covariant _$TransferSaved rowSaved,
    Set<String>? names,
  ) {
    Transfer m = this as Transfer;
    if (names == null || names.contains('code')) {
      m.code = row.code;
      saved.code = rowSaved.code;
    }
    if (names == null || names.contains('from')) {
      m.from = row.from;
      saved.from = rowSaved.from;
    }
    if (names == null || names.contains('to')) {
      m.to = row.to;
      saved.to = rowSaved.to;
    }
    if (names == null || names.contains('created_at')) {
      m.createdAt = row.createdAt;
      saved.createdAt = rowSaved.createdAt;
    }
    if (names == null || names.contains('updated_at')) {
      m.updatedAt = row.updatedAt;
      saved.updatedAt = rowSaved.updatedAt;
    }
  }

  @override
  void writeJson(JsonWriter writer) {
    Transfer m = this as Transfer;
    writer.startObject();
    writer.key('id');
    if (m.id case ObjectId v) {
      const ObjectIdCodec().writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('code');
    writer.string(m.code);
    writer.key('from');
    writer.string(m.from);
    writer.key('to');
    writer.string(m.to);
    writer.key('created_at');
    writer.dateTime(m.createdAt);
    writer.key('updated_at');
    writer.dateTime(m.updatedAt);
    writer.endObject();
  }
}

/// The values of a [Transfer] in the database.
final class _$TransferSaved extends SavedValues {
  _$TransferSaved(
    this.code,
    this.from,
    this.to,
    this.createdAt,
    this.updatedAt,
  );

  String? code;
  String? from;
  String? to;
  DateTime? createdAt;
  DateTime? updatedAt;
}

/// Reads and writes [Transfer] as BSON.
final class TransferCodec implements BsonCodec<Transfer> {
  const TransferCodec();

  static final BsonFields _names = BsonFields(const <String>[
    '_id',
    'code',
    'from',
    'to',
    'created_at',
    'updated_at',
  ]);

  @override
  Transfer read(BsonReader reader) {
    final BsonFields names = _names;
    final Transfer m = Transfer();
    while (true) {
      switch (reader.nextField(names)) {
        case 0:
          if (!reader.isNull) m.id = reader.readObjectId();
        case 1:
          if (!reader.isNull) m.code = reader.readString();
        case 2:
          if (!reader.isNull) m.from = reader.readString();
        case 3:
          if (!reader.isNull) m.to = reader.readString();
        case 4:
          if (!reader.isNull) m.createdAt = reader.readDateTime();
        case 5:
          if (!reader.isNull) m.updatedAt = reader.readDateTime();

        case BsonFields.end:
          m.$markSaved();
          return m;
      }
    }
  }

  @override
  void write(BsonWriter writer, Transfer value) {
    if (value.id case ObjectId v) writer.writeObjectId('_id', v);
    if (value.code case String v) writer.writeString('code', v);
    if (value.from case String v) writer.writeString('from', v);
    if (value.to case String v) writer.writeString('to', v);
    if (value.createdAt case DateTime v) writer.writeDateTime('created_at', v);
    if (value.updatedAt case DateTime v) writer.writeDateTime('updated_at', v);
  }
}

/// The fields of [Transfer] for queries, changes and indexes.
abstract final class TransferFields {
  static const ModelField<Transfer, ObjectId> id =
      ModelField<Transfer, ObjectId>('_id', const ObjectIdCodec());
  static const ModelField<Transfer, String> code = ModelField<Transfer, String>(
    'code',
    const StringCodec(),
  );
  static const ModelField<Transfer, String> from = ModelField<Transfer, String>(
    'from',
    const StringCodec(),
  );
  static const ModelField<Transfer, String> to = ModelField<Transfer, String>(
    'to',
    const StringCodec(),
  );
  static const ModelField<Transfer, DateTime> createdAt =
      ModelField<Transfer, DateTime>('created_at', const DateTimeCodec());
  static const ModelField<Transfer, DateTime> updatedAt =
      ModelField<Transfer, DateTime>('updated_at', const DateTimeCodec());
}
