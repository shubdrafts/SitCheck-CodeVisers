/// Razorpay checkout configuration.
///
/// ---------------------------------------------------------------------
///  DO NOT EDIT THE KEY BELOW BY HAND.
///
///  Put it in  keys.properties  (repo root) and run:
///      python tool/apply_keys.py
///
///  That is the single place every key lives; this file is one of six
///  targets the script stamps.
/// ---------------------------------------------------------------------
///
///  Only the KEY ID belongs here. It is designed to be public - it appears
///  in every checkout request and cannot move money on its own.
///
///  The KEY SECRET must NEVER appear anywhere in this repo. Anyone can pull
///  strings out of an installed APK. The secret is only needed for
///  server-side order creation and signature verification, neither of which
///  this demo flow uses.
///
///  To keep the key out of the build entirely:
///      flutter run --dart-define=RAZORPAY_KEY_ID=rzp_test_xxxxxxxx
///  A --dart-define wins over the literal below when both are present.
class RazorpayConfig {
  /// Test-mode key id. Live keys (rzp_live_) require full KYC and are
  /// deliberately not used here - this is a demo payment flow.
  static const keyId = String.fromEnvironment(
    // First arg is the --dart-define NAME to look up, not a value.
    'RAZORPAY_KEY_ID',
    // Fallback used when no --dart-define is passed. KEY ID only.
    defaultValue: 'PASTE_YOUR_RAZORPAY_TEST_KEY_ID_HERE',
  );

  /// Shown on the checkout sheet.
  static const companyName = 'SitCheck';
  static const currency = 'INR';

  /// Flat booking fee per table, in paise. Razorpay works in the smallest
  /// currency unit, so 20000 paise = Rs.200.00. Keeping money as an int
  /// avoids floating-point rounding.
  static const bookingFeePaisePerTable = 20000;

  static bool get isConfigured =>
      keyId.startsWith('rzp_') && !keyId.contains('PASTE_YOUR');

  /// True for test-mode keys. Used to label the UI so a demo payment is
  /// never mistaken for a real one.
  static bool get isTestMode => keyId.startsWith('rzp_test_');
}
