class R {
  R._();
  static const String login = '/auth/login';
  static const String register = '/auth/register';

  static const String home = '/home';
  static const String transactions = '/transactions';
  static const String purchase = '/purchase';

  // Online Purchase
  static const String onlineBrands = '/online/brands';

  // About
  static const String about = '/about';

  static const String accountBalanceHistory = '/account/balance-history';
  static const String accountMyDashboard = '/account/my-dashboard';
  static const String accountProfile = '/account/profile';

  static const String adminUserBrandProfit = '/admin/user-brand-profit';
  static const String adminPricingGroups = '/admin/pricing-groups';
  static const String adminDealerPricingGroups = '/admin/dealer-pricing-groups';
  static const String adminPrepaidStock = '/admin/prepaid-stock';
  static const String adminTerranetStock = '/admin/terranet-stock';
  static const String adminProviderBalance = '/admin/provider-balance';
  static const String adminWorkspaceOps = '/admin/workspace-ops';
  static const String adminWorkspaceTransactionCleanup =
      '/admin/workspace-transaction-cleanup';
  static const String adminInputRuleRestrict = '/admin/input-rule-restrict';
  static const String adminPanel = '/admin-panel';
  static const String adminBatchRefill = '/admin/batch-refill';
  static const String adminBatchRefillGrid = '/admin/batch-refill/:sheetId';
}
