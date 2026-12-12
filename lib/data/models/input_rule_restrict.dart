/// Admin ▸ Alfa/Touch restriction.
///
/// GET/POST `api/online/input-rules/restrict-active/` (superuser, main only).
class InputRuleInfo {
  final String name;
  final String label;
  final String enforcement;
  final bool active;

  const InputRuleInfo({
    required this.name,
    required this.label,
    required this.enforcement,
    required this.active,
  });

  factory InputRuleInfo.fromJson(Map<String, dynamic> m) => InputRuleInfo(
        name: (m['name'] ?? '').toString(),
        label: (m['label'] ?? m['name'] ?? '').toString(),
        enforcement: (m['enforcement'] ?? '').toString(),
        active: m['active'] == true,
      );
}

class InputRuleRestrictItem {
  final int brandId;
  final String brandName;
  final String product;
  final String sector;
  final String? rule;
  final String? param;

  /// `phone` (recognised phone field) or `first` (fallback to first param).
  final String? paramSource;
  final List<String> params;

  /// `tag`, `already_tagged`, `no_params`, `conflict` or `rule_missing`.
  final String action;

  const InputRuleRestrictItem({
    required this.brandId,
    required this.brandName,
    required this.product,
    required this.sector,
    required this.rule,
    required this.param,
    required this.paramSource,
    required this.params,
    required this.action,
  });

  factory InputRuleRestrictItem.fromJson(Map<String, dynamic> m) =>
      InputRuleRestrictItem(
        brandId: (m['brand_id'] as num?)?.toInt() ?? 0,
        brandName: (m['brand_name'] ?? '').toString(),
        product: (m['product'] ?? '').toString(),
        sector: (m['sector'] ?? '').toString(),
        rule: m['rule']?.toString(),
        param: m['param']?.toString(),
        paramSource: m['param_source']?.toString(),
        params: (m['params'] is List)
            ? (m['params'] as List).map((e) => e.toString()).toList()
            : const <String>[],
        action: (m['action'] ?? '').toString(),
      );
}

class InputRuleRestrictPlan {
  final List<InputRuleInfo> rules;
  final List<InputRuleRestrictItem> items;

  const InputRuleRestrictPlan({required this.rules, required this.items});

  factory InputRuleRestrictPlan.fromJson(Map<String, dynamic> m) =>
      InputRuleRestrictPlan(
        rules: (m['rules'] is List)
            ? (m['rules'] as List)
                .whereType<Map>()
                .map((e) => InputRuleInfo.fromJson(e.cast<String, dynamic>()))
                .toList()
            : const <InputRuleInfo>[],
        items: (m['items'] is List)
            ? (m['items'] as List)
                .whereType<Map>()
                .map((e) =>
                    InputRuleRestrictItem.fromJson(e.cast<String, dynamic>()))
                .toList()
            : const <InputRuleRestrictItem>[],
      );

  List<InputRuleRestrictItem> withAction(String action) =>
      items.where((i) => i.action == action).toList();
}

class InputRuleRestrictApplyResult {
  final int taggedCount;
  final List<int> skippedIds;
  final InputRuleRestrictPlan? plan;

  const InputRuleRestrictApplyResult({
    required this.taggedCount,
    required this.skippedIds,
    required this.plan,
  });

  factory InputRuleRestrictApplyResult.fromJson(Map<String, dynamic> m) =>
      InputRuleRestrictApplyResult(
        taggedCount: (m['tagged_count'] as num?)?.toInt() ?? 0,
        skippedIds: (m['skipped_ids'] is List)
            ? (m['skipped_ids'] as List)
                .map((e) => (e as num).toInt())
                .toList()
            : const <int>[],
        plan: (m['plan'] is Map)
            ? InputRuleRestrictPlan.fromJson(
                (m['plan'] as Map).cast<String, dynamic>())
            : null,
      );
}
