/// Same rule as the backend (accounts/phone.py): 8 local digits, or an
/// international number starting with + (or 00). Separators are ignored.
String? validatePhone(String? value) {
  final phone = (value ?? '').replaceAll(RegExp(r'[\s().-]'), '');
  if (phone.isEmpty) return 'Phone number is required.';
  if (RegExp(r'^([0-9]{8}|(\+|00)[0-9]{8,15})$').hasMatch(phone)) return null;
  return 'Enter 8 digits (03123456) or +country code and number.';
}
