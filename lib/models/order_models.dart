class DeliveryAddress {
  const DeliveryAddress({
    required this.id,
    required this.label,
    required this.recipientName,
    required this.phone,
    required this.line1,
    required this.city,
    required this.state,
    required this.postalCode,
    required this.country,
    required this.isDefault,
    this.line2,
  });

  final int id;
  final String label;
  final String recipientName;
  final String phone;
  final String line1;
  final String? line2;
  final String city;
  final String state;
  final String postalCode;
  final String country;
  final bool isDefault;

  String get formattedSummary {
    final parts = <String>[
      line1,
      if (line2 != null && line2!.isNotEmpty) line2!,
      '$city, $state $postalCode',
      country,
    ];
    return parts.join(', ');
  }

  factory DeliveryAddress.fromJson(Map<String, dynamic> j) => DeliveryAddress(
        id: (j['id'] as num?)?.toInt() ?? 0,
        label: j['label'] as String? ?? 'Home',
        recipientName: j['recipientName'] as String? ?? '',
        phone: j['phone'] as String? ?? '',
        line1: j['line1'] as String? ?? '',
        line2: j['line2'] as String?,
        city: j['city'] as String? ?? '',
        state: j['state'] as String? ?? '',
        postalCode: j['postalCode'] as String? ?? '',
        country: j['country'] as String? ?? 'India',
        isDefault: j['isDefault'] as bool? ?? false,
      );
}

class OrderItemRecord {
  const OrderItemRecord({
    required this.id,
    required this.sku,
    required this.productName,
    required this.size,
    required this.colour,
    required this.unitPrice,
    required this.quantity,
    required this.lineTotal,
  });

  final int id;
  final String sku;
  final String productName;
  final String size;
  final String colour;
  final double unitPrice;
  final int quantity;
  final double lineTotal;

  factory OrderItemRecord.fromJson(Map<String, dynamic> j) => OrderItemRecord(
        id: (j['id'] as num?)?.toInt() ?? 0,
        sku: j['sku'] as String? ?? '',
        productName: j['productName'] as String? ?? '',
        size: j['size'] as String? ?? '',
        colour: j['colour'] as String? ?? '',
        unitPrice: (j['unitPrice'] as num?)?.toDouble() ?? 0.0,
        quantity: (j['quantity'] as num?)?.toInt() ?? 1,
        lineTotal: (j['lineTotal'] as num?)?.toDouble() ?? 0.0,
      );
}

class OrderPaymentRecord {
  const OrderPaymentRecord({
    required this.provider,
    required this.method,
    required this.amount,
    required this.status,
  });

  final String provider;
  final String method;
  final double amount;
  final String status;

  String get methodLabel =>
      method == 'cod' ? 'Cash on Delivery' : method.toUpperCase();

  factory OrderPaymentRecord.fromJson(Map<String, dynamic> j) =>
      OrderPaymentRecord(
        provider: j['provider'] as String? ?? 'cash_on_delivery',
        method: j['method'] as String? ?? 'cod',
        amount: (j['amount'] as num?)?.toDouble() ?? 0.0,
        status: j['status'] as String? ?? 'pending',
      );
}

class OrderShipmentRecord {
  const OrderShipmentRecord({
    required this.carrier,
    required this.trackingNumber,
    required this.status,
    this.trackingUrl,
    this.estimatedDeliveryAt,
    this.deliveredAt,
  });

  final String carrier;
  final String trackingNumber;
  final String status;
  final String? trackingUrl;
  final String? estimatedDeliveryAt;
  final String? deliveredAt;

  factory OrderShipmentRecord.fromJson(Map<String, dynamic> j) =>
      OrderShipmentRecord(
        carrier: j['carrier'] as String? ?? '',
        trackingNumber: j['trackingNumber'] as String? ?? '',
        status: j['status'] as String? ?? 'in_transit',
        trackingUrl: j['trackingUrl']?.toString(),
        estimatedDeliveryAt: j['estimatedDeliveryAt']?.toString(),
        deliveredAt: j['deliveredAt']?.toString(),
      );
}

class OrderStatusEvent {
  const OrderStatusEvent({
    required this.toStatus,
    required this.createdAt,
    this.note,
  });

  final String toStatus;
  final String createdAt;
  final String? note;

  factory OrderStatusEvent.fromJson(Map<String, dynamic> j) => OrderStatusEvent(
        toStatus: j['toStatus'] as String? ?? '',
        createdAt: j['createdAt'] as String? ?? '',
        note: j['note']?.toString(),
      );
}

class OrderRecord {
  const OrderRecord({
    required this.id,
    required this.orderNumber,
    required this.subtotal,
    required this.shippingFee,
    required this.discountAmount,
    required this.totalAmount,
    required this.status,
    required this.canCancel,
    required this.createdAt,
    required this.shippingSummary,
    required this.shippingRecipient,
    required this.shippingPhone,
    required this.items,
    this.payment,
    this.notes,
    this.shipment,
    this.statusHistory = const <OrderStatusEvent>[],
  });

  final int id;
  final String orderNumber;
  final double subtotal;
  final double shippingFee;
  final double discountAmount;
  final double totalAmount;
  final String status;
  final bool canCancel;
  final String createdAt;
  final String shippingSummary;
  final String shippingRecipient;
  final String shippingPhone;
  final List<OrderItemRecord> items;
  final OrderPaymentRecord? payment;
  final String? notes;
  final OrderShipmentRecord? shipment;
  final List<OrderStatusEvent> statusHistory;

  factory OrderRecord.fromJson(Map<String, dynamic> j) {
    final addr = j['shippingAddress'] as Map<String, dynamic>? ?? {};
    final line2 = addr['line2']?.toString();
    final parts = <String>[
      if ((addr['line1']?.toString() ?? '').isNotEmpty) addr['line1'].toString(),
      if (line2 != null && line2.isNotEmpty) line2,
      '${addr['city'] ?? ''}, ${addr['state'] ?? ''} ${addr['postalCode'] ?? ''}',
      if ((addr['country']?.toString() ?? '').isNotEmpty) addr['country'].toString(),
    ];

    final payJson = j['payment'] as Map<String, dynamic>?;
    final shipJson = j['shipment'] as Map<String, dynamic>?;
    return OrderRecord(
      id: (j['id'] as num?)?.toInt() ?? 0,
      orderNumber: j['orderNumber'] as String? ?? '',
      subtotal: (j['subtotal'] as num?)?.toDouble() ?? 0.0,
      shippingFee: (j['shippingFee'] as num?)?.toDouble() ?? 0.0,
      discountAmount: (j['discountAmount'] as num?)?.toDouble() ?? 0.0,
      totalAmount: (j['totalAmount'] as num?)?.toDouble() ?? 0.0,
      status: j['status'] as String? ?? 'pending',
      canCancel: j['canCancel'] as bool? ?? false,
      createdAt: j['createdAt'] as String? ?? '',
      shippingSummary: parts.join(', '),
      shippingRecipient: addr['recipientName']?.toString() ?? '',
      shippingPhone: addr['phone']?.toString() ?? '',
      items: (j['items'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .map(OrderItemRecord.fromJson)
          .toList(),
      payment: payJson == null ? null : OrderPaymentRecord.fromJson(payJson),
      notes: j['notes']?.toString(),
      shipment: shipJson == null ? null : OrderShipmentRecord.fromJson(shipJson),
      statusHistory: (j['statusHistory'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .map(OrderStatusEvent.fromJson)
          .toList(),
    );
  }
}
