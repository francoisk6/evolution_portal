import 'package:flutter/material.dart';

/// Soft rounded status label (V2): tinted background, coloured text.
/// [color] is the status colour from AppColors (success / pending / failed).
class StatusPill extends StatelessWidget {
  final String status;
  final Color color;
  const StatusPill({super.key, required this.status, required this.color});

  @override
  Widget build(BuildContext context) {
    final raw = status.trim();
    final label = raw.isEmpty
        ? '—'
        : '${raw[0].toUpperCase()}${raw.substring(1).toLowerCase()}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
