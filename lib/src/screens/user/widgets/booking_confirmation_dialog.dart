import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../theme/app_theme.dart';

/// Shown after a booking succeeds.
///
/// Replaces a SnackBar that was fired immediately before `Navigator.pop()` -
/// it was attached to the bottom sheet being dismissed, so in practice the
/// user saw nothing at all and had no idea whether the payment went through.
/// A dialog blocks until acknowledged and carries the payment reference,
/// which is what someone actually wants after paying.
class BookingConfirmationDialog extends StatelessWidget {
  const BookingConfirmationDialog({
    super.key,
    required this.tableLabels,
    required this.bookingDateTime,
    required this.guestName,
    this.paymentId,
    this.amountPaise,
  });

  final List<String> tableLabels;
  final DateTime bookingDateTime;
  final String guestName;

  /// Razorpay's 'pay_XXXX'. Null when the booking was made without payment
  /// (web, or no key configured).
  final String? paymentId;
  final int? amountPaise;

  static Future<void> show(
    BuildContext context, {
    required List<String> tableLabels,
    required DateTime bookingDateTime,
    required String guestName,
    String? paymentId,
    int? amountPaise,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BookingConfirmationDialog(
        tableLabels: tableLabels,
        bookingDateTime: bookingDateTime,
        guestName: guestName,
        paymentId: paymentId,
        amountPaise: amountPaise,
      ),
    );
  }

  bool get _isPaid => paymentId != null && paymentId!.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final dateLabel = DateFormat('EEE, d MMM').format(bookingDateTime);
    final timeLabel = DateFormat('h:mm a').format(bookingDateTime);

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      contentPadding: const EdgeInsets.fromLTRB(24, 28, 24, 8),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: const BoxDecoration(
              color: Color(0x1A4CAF50),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.check_circle, color: Color(0xFF2E7D32), size: 44),
          ),
          const SizedBox(height: 18),
          Text(
            _isPaid ? 'Payment successful' : 'Booking confirmed',
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .titleLarge
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            _isPaid
                ? 'Your table is reserved and payment is complete.'
                : 'Your table is reserved.',
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .bodyMedium
                ?.copyWith(color: Colors.black54),
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFFF7F4EF),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              children: [
                _Row(
                  label: tableLabels.length > 1 ? 'Tables' : 'Table',
                  value: tableLabels.join(', '),
                ),
                _Row(label: 'When', value: '$dateLabel  ·  $timeLabel'),
                _Row(label: 'Name', value: guestName.isEmpty ? '-' : guestName),
                if (amountPaise != null && amountPaise! > 0)
                  _Row(
                    label: 'Amount paid',
                    // Stored in paise, shown in rupees.
                    value: '₹${(amountPaise! / 100).toStringAsFixed(2)}',
                  ),
                if (_isPaid)
                  _Row(label: 'Payment ID', value: paymentId!, mono: true),
              ],
            ),
          ),
          if (_isPaid) ...[
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.info_outline, size: 15, color: Colors.grey.shade600),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'Test mode - no real money was charged.',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: Colors.grey.shade600),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
      actions: [
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryRed,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Done'),
          ),
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value, this.mono = false});

  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: Colors.black54),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFamily: mono ? 'monospace' : null,
                    fontSize: mono ? 12 : null,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}
