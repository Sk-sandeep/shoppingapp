import '../utils/json_response.dart';

/// Modular payment gateway interface prepared for future online providers
/// (e.g., Razorpay / Stripe) without activating any paid service prematurely.
///
/// Security: NEVER accepts or stores raw card numbers, CVVs, or UPI PINs.
abstract class PaymentGateway {
  String get providerName;
  bool get isConfigured;

  /// Verifies a payment reference server-side.
  Future<bool> verifyPayment({
    required String transactionRef,
    required double expectedAmount,
  });

  /// Initiates a refund through the provider (never simulates real payouts).
  Future<String?> initiateRefund({
    required String paymentRef,
    required double amount,
    required String reason,
  });
}

/// Active Cash-on-Delivery provider (manual fulfillment reconciliation).
class CashOnDeliveryGateway implements PaymentGateway {
  const CashOnDeliveryGateway();

  @override
  String get providerName => 'cash_on_delivery';

  @override
  bool get isConfigured => true;

  @override
  Future<bool> verifyPayment({
    required String transactionRef,
    required double expectedAmount,
  }) async =>
      true;

  @override
  Future<String?> initiateRefund({
    required String paymentRef,
    required double amount,
    required String reason,
  }) async =>
      null; // Manual bank/cash refund recorded by admin.
}

/// Placeholder guard for online gateways (UPI / Card / Net Banking).
/// Always rejects cleanly instead of simulating fake successful payments.
class UnconfiguredOnlineGateway implements PaymentGateway {
  const UnconfiguredOnlineGateway(this.providerName);

  @override
  final String providerName;

  @override
  bool get isConfigured => false;

  @override
  Future<bool> verifyPayment({
    required String transactionRef,
    required double expectedAmount,
  }) async {
    throw ApiException(
      501,
      'Online payment gateway "$providerName" is not activated. Configure credentials before accepting online payments.',
      code: 'GATEWAY_NOT_CONFIGURED',
    );
  }

  @override
  Future<String?> initiateRefund({
    required String paymentRef,
    required double amount,
    required String reason,
  }) async {
    throw ApiException(
      501,
      'Automated refunds via "$providerName" require an active gateway integration. Record manual refunds only after actual payout.',
      code: 'GATEWAY_NOT_CONFIGURED',
    );
  }
}
