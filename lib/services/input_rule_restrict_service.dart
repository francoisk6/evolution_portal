import '../data/models/input_rule_restrict.dart';
import 'api_service.dart';

class InputRuleRestrictService {
  InputRuleRestrictService._();
  static final InputRuleRestrictService instance = InputRuleRestrictService._();

  Future<InputRuleRestrictPlan> preview() async {
    final m = await ApiService.instance.getInputRuleRestrictPlan();
    return InputRuleRestrictPlan.fromJson(m);
  }

  Future<InputRuleRestrictApplyResult> apply(List<int> brandIds) async {
    final m = await ApiService.instance.applyInputRuleRestrict(brandIds);
    return InputRuleRestrictApplyResult.fromJson(m);
  }
}
