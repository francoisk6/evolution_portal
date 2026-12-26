/// Money travels as strings with two decimals. The app adds it up in whole
/// cents, so a total never picks up floating-point noise.
int? parseCents(String? raw) {
  final m = RegExp(r'^([+-]?)(\d*)(?:\.(\d{0,2})0*)?$')
      .firstMatch((raw ?? '').replaceAll(',', '').trim());
  if (m == null) return null;
  final whole = m[2]!, part = m[3] ?? '';
  if ((whole.isEmpty && part.isEmpty) || whole.length > 12) return null;
  final v = (whole.isEmpty ? 0 : int.parse(whole)) * 100 +
      int.parse(part.padRight(2, '0'));
  return m[1] == '-' ? -v : v;
}

String centsText(int cents) {
  final a = cents.abs();
  return '${cents < 0 ? '-' : ''}${a ~/ 100}.${(a % 100).toString().padLeft(2, '0')}';
}

/// "01/12/2026" from "2026-12-01".
String showDay(String? iso) {
  if (iso == null) return '';
  final p = iso.split('-');
  return p.length == 3 ? '${p[2]}/${p[1]}/${p[0]}' : iso;
}

String showSpan(String? from, String? to) => from == null
    ? ''
    : (to == null || to == from)
        ? showDay(from)
        : '${showDay(from).substring(0, 5)} to ${showDay(to)}';

const kindOrders = 'orders', kindCorrection = 'correction', kindTopup = 'topup';

String kindLabel(String kind) => switch (kind) {
      kindOrders => 'Orders',
      kindCorrection => 'Correction',
      _ => 'Top-up',
    };

typedef Json = Map<String, dynamic>;

List<Json> _list(dynamic v) =>
    [for (final e in (v as List?) ?? const []) (e as Map).cast<String, dynamic>()];

class ProviderInfo {
  final int id;
  final String name, currency;
  ProviderInfo.fromJson(Json j)
      : id = j['id'] as int,
        name = '${j['name']}',
        currency = '${j['currency']}';
}

class ProviderCheckResult {
  final DateTime? at;

  /// The day the check reports on: the nightly run is for the day before.
  final DateTime? day;
  final bool automatic;
  final String sheet, status;
  final String? provider, difference;
  ProviderCheckResult.fromJson(Json j)
      : at = DateTime.tryParse('${j['checked_at']}')?.toLocal(),
        day = DateTime.tryParse('${j['for_date']}'),
        automatic = j['automatic'] == true,
        sheet = '${j['sheet_balance']}',
        status = '${j['status']}',
        provider = j['provider_balance'] as String?,
        difference = j['difference'] as String?;
  bool get match => status == 'match';
  bool get unreadable => status == 'unreadable';
}

class ReviewOrder {
  final int transactionId;
  final String date, brand, status, amount, reason;
  final bool counted;
  ReviewOrder.fromJson(Json j)
      : transactionId = j['transaction_id'] as int,
        date = '${j['date']}',
        brand = '${j['brand']}',
        status = '${j['status']}',
        amount = '${j['amount']}',
        reason = '${j['reason']}',
        counted = j['counted'] == true;
}

/// One grid line. Immutable, so an undo step is just the previous list.
class SheetRow {
  /// Stable for the life of the row in the grid (server rows and new ones).
  final String key;

  /// Null for a row that is not stored: an automatic day or a new row.
  final int? id;
  final String kind;

  /// Calculated from our orders; typing an amount turns it into a stored row.
  final bool auto;
  final String? from, to;
  final String note, amount;
  final String? system;

  const SheetRow({
    required this.key,
    this.id,
    required this.kind,
    this.auto = false,
    this.from,
    this.to,
    this.note = '',
    this.amount = '',
    this.system,
  });

  SheetRow.fromJson(Json j)
      : key = j['id'] == null ? 'auto-${j['date_from']}' : 'id-${j['id']}',
        id = j['id'] as int?,
        kind = '${j['kind']}',
        auto = j['auto'] == true,
        from = j['date_from'] as String?,
        to = j['date_to'] as String?,
        note = '${j['note'] ?? ''}',
        amount = '${j['amount']}',
        system = j['system_amount'] as String?;

  SheetRow edit({String? from, String? to, String? note, String? amount}) =>
      SheetRow(
        key: key,
        id: id,
        kind: kind,
        auto: auto,
        from: from ?? this.from,
        to: to ?? this.to,
        note: note ?? this.note,
        amount: amount ?? this.amount,
        system: system,
      );

  bool sameAs(SheetRow o) =>
      from == o.from &&
      to == o.to &&
      note.trim() == o.note.trim() &&
      amount.trim() == o.amount.trim();

  Json toJson() => {
        if (id != null) 'id': id,
        'kind': kind,
        'date_from': from,
        'date_to': to,
        'note': note.trim(),
        'amount': amount.replaceAll(',', '').trim(),
      };
}

class ProviderSheetData {
  final ProviderInfo provider;
  final String month, opening, closing;
  final List<String> months;
  final bool exists, openingEditable;
  final List<SheetRow> rows;
  final List<ReviewOrder> review;
  final ProviderCheckResult? lastCheck;

  ProviderSheetData.fromJson(Json j)
      : provider = ProviderInfo.fromJson((j['provider'] as Map).cast()),
        month = '${j['month']}',
        months = [for (final m in (j['months'] as List?) ?? const []) '$m'],
        exists = j['exists'] == true,
        opening = '${j['opening_balance'] ?? '0.00'}',
        closing = '${j['closing_balance'] ?? '0.00'}',
        openingEditable = j['opening_editable'] == true,
        rows = [for (final r in _list(j['rows'])) SheetRow.fromJson(r)],
        review = [for (final r in _list(j['review'])) ReviewOrder.fromJson(r)],
        lastCheck = j['last_check'] == null
            ? null
            : ProviderCheckResult.fromJson((j['last_check'] as Map).cast());
}

class ImportRow {
  final int excelRow;
  final String kind, note, amount;
  final String? from, to, system, warning;
  final bool automatic;
  ImportRow.fromJson(Json j)
      : excelRow = j['excel_row'] as int,
        kind = '${j['kind']}',
        note = '${j['note'] ?? ''}',
        amount = '${j['amount']}',
        from = j['date_from'] as String?,
        to = j['date_to'] as String?,
        system = j['system_amount'] as String?,
        warning = j['warning'] as String?,
        automatic = j['automatic'] == true;
}

class ImportPreview {
  final String tab, month, opening, total;
  final String? excelTotal;
  final List<String> tabs, errors;
  final bool canSave;
  final int replaces, keeps;
  final List<ImportRow> rows;
  ImportPreview.fromJson(Json j)
      : tab = '${j['tab']}',
        month = '${j['month']}',
        opening = '${j['opening_balance']}',
        total = '${j['total']}',
        excelTotal = j['excel_total'] as String?,
        tabs = [for (final t in (j['tabs'] as List?) ?? const []) '$t'],
        errors = [for (final e in (j['errors'] as List?) ?? const []) '$e'],
        canSave = j['can_save'] == true,
        replaces = (j['replaces_rows'] as int?) ?? 0,
        keeps = (j['keeps_app_rows'] as int?) ?? 0,
        rows = [for (final r in _list(j['rows'])) ImportRow.fromJson(r)];
}
