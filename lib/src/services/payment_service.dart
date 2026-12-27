import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

import '../config/razorpay_config.dart';

/// Outcome of a checkout attempt.
enum PaymentOutcome { success, failed, cancelled, notConfigured }

class PaymentResult {
  const PaymentResult(this.outcome, {this.paymentId, this.message});

  final PaymentOutcome outcome;

  /// Razorpay's 'pay_XXXX' reference, only set on success.
  final String? paymentId;
  final String? message;

  bool get isSuccess => outcome == PaymentOutcome.success;
}

/// Thin wrapper that turns Razorpay's callback-based SDK into a single
/// awaitable call.
///
/// SCOPE - this is a DEMO payment flow, deliberately:
///   * No server-side order is created, so no `order_id` is sent. Proper
///     integration creates an order with the key SECRET first; that secret
///     cannot live in the app, so it would need an endpoint on the Spring
///     Boot service. Checkout works without it in test mode.
///   * Consequently the payment signature is NOT verified. A returned
///     payment id proves the checkout sheet reported success, not that
///     money was captured. Do not ship this as-is to production.
///
/// Usage: create one per screen, await [checkout], and call [dispose] from
/// the widget's dispose() - Razorpay leaks its handlers otherwise.
class PaymentService {
  static bool get _isMobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Razorpay? _razorpay;
  Completer<PaymentResult>? _pending;

  /// Opens the Razorpay checkout sheet and completes when the user finishes,
  /// fails, or dismisses it. Never throws.
  Future<PaymentResult> checkout({
    required int amountPaise,
    required String description,
    String? customerName,
    String? customerPhone,
    String? customerEmail,
  }) async {
    // razorpay_flutter registers Android and iOS plugins only - on web or
    // desktop the SDK isn't there at all, and calling it throws
    // MissingPluginException. Treat those platforms like "no key set" so
    // the booking flow still completes instead of dead-ending.
    if (kIsWeb || !_isMobile) {
      return const PaymentResult(
        PaymentOutcome.notConfigured,
        message: 'Payments are only available on Android and iOS.',
      );
    }

    if (!RazorpayConfig.isConfigured) {
      return const PaymentResult(
        PaymentOutcome.notConfigured,
        message: 'Razorpay key not set. Paste your rzp_test_ key id into '
            'lib/src/config/razorpay_config.dart',
      );
    }

    if (amountPaise <= 0) {
      return const PaymentResult(
        PaymentOutcome.failed,
        message: 'Invalid payment amount.',
      );
    }

    // A checkout already in flight - don't open a second sheet over it.
    if (_pending != null && !_pending!.isCompleted) {
      return const PaymentResult(
        PaymentOutcome.failed,
        message: 'A payment is already in progress.',
      );
    }

    final completer = Completer<PaymentResult>();
    _pending = completer;

    _razorpay ??= Razorpay()
      ..on(Razorpay.EVENT_PAYMENT_SUCCESS, _onSuccess)
      ..on(Razorpay.EVENT_PAYMENT_ERROR, _onError)
      ..on(Razorpay.EVENT_EXTERNAL_WALLET, _onExternalWallet);

    try {
      _razorpay!.open({
        'key': RazorpayConfig.keyId,
        'amount': amountPaise, // paise, not rupees
        'currency': RazorpayConfig.currency,
        'name': RazorpayConfig.companyName,
        'description': description,
        'timeout': 300, // seconds; closes itself rather than hanging the flow
        // Razorpay narrows the offered payment methods when it has no
        // contact/email to work with - UPI in particular is often hidden.
        // Always send both, falling back to placeholders in test mode.
        'prefill': {
          'contact': (customerPhone != null && customerPhone.isNotEmpty)
              ? customerPhone
              : '9999999999',
          'email': (customerEmail != null && customerEmail.isNotEmpty)
              ? customerEmail
              : 'demo@sitcheck.app',
          if (customerName != null && customerName.isNotEmpty)
            'name': customerName,
        },
        // No 'method' filter on purpose: restricting it here would hide
        // whatever is enabled on the account. What actually shows is
        // controlled by Razorpay Dashboard -> Settings -> Configuration ->
        // Payment Methods.
        'send_sms_hash': true,
        'theme': {'color': '#E23744'},
      });
    } catch (e) {
      debugPrint('PaymentService: could not open checkout - $e');
      _pending = null;
      return PaymentResult(PaymentOutcome.failed, message: e.toString());
    }

    return completer.future;
  }

  void _onSuccess(PaymentSuccessResponse response) {
    _complete(PaymentResult(
      PaymentOutcome.success,
      paymentId: response.paymentId,
    ));
  }

  void _onError(PaymentFailureResponse response) {
    // Razorpay reports a user-dismissed sheet as an error too. Separating it
    // matters: a cancelled booking should not read as a failed payment.
    final isCancelled = response.code == Razorpay.PAYMENT_CANCELLED;
    _complete(PaymentResult(
      isCancelled ? PaymentOutcome.cancelled : PaymentOutcome.failed,
      message: isCancelled
          ? 'Payment cancelled.'
          : (response.message ?? 'Payment failed.'),
    ));
  }

  void _onExternalWallet(ExternalWalletResponse response) {
    // The user chose an external wallet; the SDK hands off and we get no
    // further callback, so this flow cannot be confirmed here.
    _complete(PaymentResult(
      PaymentOutcome.failed,
      message: 'External wallet (${response.walletName ?? 'unknown'}) '
          'is not supported in this demo.',
    ));
  }

  void _complete(PaymentResult result) {
    final pending = _pending;
    _pending = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete(result);
    }
  }

  /// Must be called from the owning widget's dispose().
  void dispose() {
    // Unblock anything still awaiting, or the caller hangs forever.
    _complete(const PaymentResult(
      PaymentOutcome.cancelled,
      message: 'Payment cancelled.',
    ));
    _razorpay?.clear();
    _razorpay = null;
  }
}
