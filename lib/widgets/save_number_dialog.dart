import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/saved_numbers_provider.dart';

/// Asks for a name and saves [number] to the account's saved numbers (or
/// renames it when already saved). Returns true when saved.
Future<bool> showSaveNumberDialog(
  BuildContext context,
  WidgetRef ref, {
  required String number,
  String name = '',
}) async {
  final n = number.trim();
  if (n.isEmpty) return false;
  final existing = ref.read(savedNumbersProvider).find(n);
  final ctl = TextEditingController(text: existing?.name ?? name);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      var busy = false;
      String? error;
      return StatefulBuilder(builder: (ctx, setLocal) {
        Future<void> save() async {
          if (busy) return;
          setLocal(() {
            busy = true;
            error = null;
          });
          try {
            await ref.read(savedNumbersProvider.notifier).save(n, ctl.text);
            if (ctx.mounted) Navigator.pop(ctx, true);
          } catch (e) {
            setLocal(() {
              busy = false;
              error = '$e'.replaceFirst('Exception: ', '');
            });
          }
        }

        return AlertDialog(
          title: Text(existing == null ? 'Save number' : 'Rename number'),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(n,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 12),
                TextField(
                  controller: ctl,
                  autofocus: true,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Name',
                    hintText: 'e.g. Ali – Alfa',
                    isDense: true,
                  ),
                  onSubmitted: (_) => save(),
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(error!,
                      style:
                          TextStyle(color: Theme.of(ctx).colorScheme.error)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: busy ? null : save,
              child: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Save'),
            ),
          ],
        );
      });
    },
  );
  ctl.dispose();
  return ok == true;
}
