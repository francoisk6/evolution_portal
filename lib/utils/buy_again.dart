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

/// Opens the order's brand page with the brand listed first and the same
/// number (and name) pre-filled. Every normal check (account lookup,
/// eligibility, price, PIN) still runs.
void buyAgain(BuildContext context, WidgetRef ref,
    {required TxContext ctx, required TxClient client}) {
  if (ctx.groupDetailId == null) return;
  ref.read(purchasePrefillProvider.notifier).state = null;
  context.go(brandPageLink(
    groupDetailId: ctx.groupDetailId!,
    groupSubdetailId: ctx.groupSubdetailId,
    brandId: ctx.brandId,
    number: client.number,
    name: client.name,
  ));
}
