import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../routing/route_names.dart';

/// Values to put into the Purchase form for one brand ("Buy again", a starred
/// brand opened with a number). The Purchase page fills its first input and
/// the name with them once, only when those fields are empty, then clears it.
class PurchasePrefill {
  final int brandId;
  final String number;
  final String name;
  const PurchasePrefill(
      {required this.brandId, required this.number, this.name = ''});
}

final purchasePrefillProvider =
    StateProvider<PurchasePrefill?>((ref) => null);

/// Brand page link for a brand: the page lists [brandId] first and, when a
/// [number] is given, pre-fills it (account lookup and Purchase form).
String brandPageLink({
  required int groupDetailId,
  int? groupSubdetailId,
  int? brandId,
  String number = '',
  String name = '',
}) {
  final qp = <String, String>{
    if (groupSubdetailId != null && groupSubdetailId > 0)
      'gsd': '$groupSubdetailId',
    if (brandId != null && brandId > 0) 'brand': '$brandId',
    if (number.trim().isNotEmpty) 'number': number.trim(),
    if (name.trim().isNotEmpty) 'name': name.trim(),
  };
  return Uri(
    path: '${R.onlineBrands}/$groupDetailId',
    queryParameters: qp.isEmpty ? null : qp,
  ).toString();
}
