import '../data/models/provider_balance.dart';
import 'api_service.dart';

class ProviderBalanceService {
  ProviderBalanceService._();
  static final ProviderBalanceService instance = ProviderBalanceService._();

  ApiService get _api => ApiService.instance;

  Json _data(Json m) => (m['data'] as Map).cast<String, dynamic>();

  Future<List<ProviderInfo>> providers() async {
    final m = await _api.getProviderBalance('providers');
    return [
      for (final p in m['data'] as List) ProviderInfo.fromJson((p as Map).cast())
    ];
  }

  Future<ProviderSheetData> sheet(int provider, String month) async =>
      ProviderSheetData.fromJson(_data(await _api.getProviderBalance(
          'sheet', {'provider': '$provider', 'month': month})));

  Future<ProviderSheetData> save(
    int provider,
    String month, {
    List<SheetRow> rows = const [],
    List<int> deleted = const [],
    String? opening,
  }) async =>
      ProviderSheetData.fromJson(_data(await _api.postProviderBalance('sheet', {
        'provider': provider,
        'month': month,
        'rows': [for (final r in rows) r.toJson()],
        'deleted': deleted,
        if (opening != null) 'opening_balance': opening,
      })));

  Future<List<ProviderCheckResult>> checks(int provider) async {
    final m = await _api.getProviderBalance('checks', {'provider': '$provider'});
    return [
      for (final c in m['data'] as List)
        ProviderCheckResult.fromJson((c as Map).cast())
    ];
  }

  Future<ProviderCheckResult> checkNow(int provider) async =>
      ProviderCheckResult.fromJson(_data(
          await _api.postProviderBalance('checks', {'provider': provider})));

  Future<ImportPreview> preview(int provider, List<int> bytes, String filename,
          {String? tab}) async =>
      ImportPreview.fromJson(_data(await _api.importProviderBalance(
          provider: provider, bytes: bytes, filename: filename, tab: tab)));

  Future<ProviderSheetData> import(
          int provider, List<int> bytes, String filename, String tab) async =>
      ProviderSheetData.fromJson(_data(await _api.importProviderBalance(
          provider: provider,
          bytes: bytes,
          filename: filename,
          tab: tab,
          save: true)));

  /// Readable text for a failed call. The server sends field errors as
  /// {"error": {"date": "..."}}; the field names mean nothing on this screen.
  String errorText(Object e) {
    final raw = _api.lastEnvelope?.body?['error'];
    if (raw is Map && e.toString().contains(raw.toString())) {
      return raw.values
          .expand((v) => v is List ? v : [v])
          .map((v) => '$v')
          .join('\n');
    }
    return e.toString().replaceFirst('Exception: ', '');
  }
}
