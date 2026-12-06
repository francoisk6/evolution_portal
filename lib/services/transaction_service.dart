import '../data/models/transaction_history.dart';
import 'api_service.dart';

class TransactionService {
  TransactionService._();
  static final TransactionService instance = TransactionService._();

  Future<TransactionListResponse> list({
    String? dateFrom,
    String? dateTo,
    int limit = 50,
    String? cursor,
    bool includeSummary = true,
    bool includeFilters = true,
    bool includeBalance = true,
    String? currency,
    String? status,
    String? statusGroup,
    String? q,
    int? userId,
    int? sectorId,
    int? categoryId,
    int? productId,
    int? brandId,
    bool? brandNotNull,
  }) async {
    final m = await ApiService.instance.getTransactions(
      dateFrom: dateFrom,
      dateTo: dateTo,
      limit: limit,
      cursor: cursor,
      includeSummary: includeSummary,
      includeFilters: includeFilters,
      includeBalance: includeBalance,
      currency: currency,
      status: status,
      statusGroup: statusGroup,
      q: q,
      userId: userId,
      sectorId: sectorId,
      categoryId: categoryId,
      productId: productId,
      brandId: brandId,
      brandNotNull: brandNotNull,
    );
    return TransactionListResponse.fromJson(m);
  }

  /// Current status per transaction id. Ids the server doesn't return
  /// (not visible to this user) are simply absent.
  Future<Map<int, String>> statuses(List<int> ids) async {
    if (ids.isEmpty) return const {};
    final m = await ApiService.instance.getTransactionStatuses(ids: ids);
    final out = <int, String>{};
    final items = m['items'];
    if (items is List) {
      for (final it in items) {
        if (it is! Map) continue;
        final id = int.tryParse('${it['id'] ?? ''}');
        final status = it['status'];
        if (id == null || status == null) continue;
        out[id] = status.toString();
      }
    }
    return out;
  }

  Future<TransactionDetail> detail(int id, {bool includeBalance = false}) async {
    final m = await ApiService.instance.getTransactionDetail(
      id: id,
      includeBalance: includeBalance,
    );
    return TransactionDetail.fromJson(m);
  }

  /// Returns the server message, e.g. "Transaction #100 reconciled by #123.".
  Future<String> reconcile(int id) async {
    final m = await ApiService.instance.postTransactionReconcile(id: id);
    return (m['message'] ?? 'Reconciled').toString();
  }


  Future<DownloadedFile> exportExcel({
    String? dateFrom,
    String? dateTo,
    String? currency,
    String? status,
    String? q,
    int? userId,
    int? sectorId,
    int? categoryId,
    int? productId,
    int? brandId,
    bool? brandNotNull,
    DownloadCancelToken? cancelToken,
  }) {
    return ApiService.instance.exportTransactionsExcel(
      dateFrom: dateFrom,
      dateTo: dateTo,
      currency: currency,
      status: status,
      q: q,
      userId: userId,
      sectorId: sectorId,
      categoryId: categoryId,
      productId: productId,
      brandId: brandId,
      brandNotNull: brandNotNull,
      cancelToken: cancelToken,
    );
  }

  Future<Map<String, dynamic>> onlinePurchaseOrderCheck({
    required String orderNumber,
    required String sectorName,
    required int transactionId,
  }) async {
    return ApiService.instance.postOnlinePurchaseOrderCheck(
      orderNumber: orderNumber,
      sectorName: sectorName,
      transactionId: transactionId,
    );
  }
}
