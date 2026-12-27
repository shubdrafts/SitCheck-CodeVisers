# Razorpay checkout.
#
# The SDK resolves payment callbacks reflectively, so R8/ProGuard strips
# the very methods it needs and release builds fail at checkout time while
# debug builds work fine. These are Razorpay's documented keep rules.
-keepattributes *Annotation*
-dontwarn com.razorpay.**
-keep class com.razorpay.** { *; }
-optimizations !method/inlining/*
-keepclasseswithmembers class * {
  public void onPayment*(...);
}

# Google Pay / UPI intent path used by Razorpay checkout.
-dontwarn com.google.android.apps.nbu.paisa.inapp.client.api.**
-keep class com.google.android.apps.nbu.paisa.inapp.client.api.** { *; }
