import 'package:dox_core/dox_core.dart';
import 'package:dox_mongo/dox_mongo.dart';

part 'account.g.dart';

@MongoModel(collection: 'accounts')
class Account extends AccountGenerator {
  @Field()
  String? name;

  @Field()
  int? balance;
}

/// One for each transfer, in the same transaction as the new balances.
@MongoModel(collection: 'transfers')
class Transfer extends TransferGenerator {
  @Field()
  String? code;

  @Field()
  String? from;

  @Field()
  String? to;
}

@Dto()
class TransferDto {
  TransferDto({required this.code, required this.from, required this.to});

  final String code;
  final String from;
  final String to;
}
