import 'package:dox_core/dox_core.dart';
import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_mongo_test_app/app/account.dart';

@Inject()
class AccountController {
  /// Moves 1 from an account to another one.
  Future<Transfer> transfer(DoxRequest req, TransferDto dto) =>
      Mongo.transaction(() async {
        Account from = await Account()
            .where(AccountFields.name, dto.from)
            .firstOrFail();
        from.balance = from.balance! - 1;
        await from.save();
        int found = await Account().where(AccountFields.name, dto.to).update(
          <Change<Account>>[AccountFields.balance.increment()],
        );
        if (found == 0) throw StateError('no account ${dto.to}');
        Transfer transfer = Transfer()
          ..code = dto.code
          ..from = dto.from
          ..to = dto.to;
        await transfer.save();
        return transfer;
      });
}
