import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/models/transaction_history.dart';
import '../state/purchase_prefill_provider.dart';
import '../state/session_provider.dart';

/// A past order can be repeated when its brand page is known and the user
/// may buy (admins browse only).
bool canBuyAgain(WidgetRef ref, TxContext ctx) =>
    !ref.read(sessionProvider).isAdmin &&
    ctx.brandId > 0 &&
    ctx.groupDetailId != null;

/// The number and name a past order was placed with.
///
/// By-email orders store them differently: the client number is the order's
/// own id (or `#uuid` before it is saved) and the client name is
/// "Name | FIELD: value | FIELD: value". Read the first field's value and
/// the plain name back from that; never hand the order id over as a number.
({String number, String name}) buyAgainClient(int txId, TxClient client) {
  final number = client.number.trim();
  final name = client.name.trim();
  final isOrderRef = number == '$txId' || number.startsWith('#');
  if (!isOrderRef) return (number: number, name: name);

  final parts = name.split('|').map((e) => e.trim()).toList();
  var value = '';
  for (final part in parts.skip(1)) {
    final i = part.indexOf(':');
    if (i <= 0) continue;
    final v = part.substring(i + 1).trim();
    if (v.isNotEmpty && v != 'None') {
      value = v;
      break;
    }
  }
  return (number: value, name: parts.first.trim());
}

/// Opens the order's brand page with the brand listed first and the same
/// number (and name) pre-filled. Every normal check (account lookup,
/// eligibility, price, PIN) still runs.
void buyAgain(BuildContext context, WidgetRef ref,
    {required int txId, required TxContext ctx, required TxClient client}) {
  if (ctx.groupDetailId == null) return;
  ref.read(purchasePrefillProvider.notifier).state = null;
  final c = buyAgainClient(txId, client);
  context.go(brandPageLink(
    groupDetailId: ctx.groupDetailId!,
    groupSubdetailId: ctx.groupSubdetailId,
    brandId: ctx.brandId,
    number: c.number,
    name: c.name,
  ));
}
