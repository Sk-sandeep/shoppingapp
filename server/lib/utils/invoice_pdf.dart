import 'dart:convert';
import 'dart:typed_data';

/// Minimal, dependency-free PDF 1.4 invoice generator using standard Helvetica fonts.
///
/// Produces valid, downloadable PDF invoices with zero external packages.
Uint8List buildInvoicePdf({
  required Map<String, dynamic> order,
  required String brandName,
  required String currencyLabel,
}) {
  String safe(Object? v) {
    final s = (v ?? '').toString();
    // Replace non-ASCII symbols (e.g. ₹) with PDF-safe ASCII label for built-in Helvetica.
    return s
        .replaceAll('₹', 'INR ')
        .replaceAll(RegExp(r'[^\x20-\x7E]'), ' ')
        .replaceAll(r'\', r'\\')
        .replaceAll('(', r'\(')
        .replaceAll(')', r'\)');
  }

  String fmtMoney(Object? v) {
    final n = double.tryParse((v ?? '0').toString()) ?? 0.0;
    final prefix = safe(currencyLabel.replaceAll('₹', 'INR '));
    return '$prefix${n.toStringAsFixed(2)}';
  }

  final addr = order['shippingAddress'] as Map<String, dynamic>? ?? const {};
  final pay = order['payment'] as Map<String, dynamic>? ?? const {};
  final ship = order['shipment'] as Map<String, dynamic>?;
  final items = (order['items'] as List? ?? const []).whereType<Map>().toList();

  final ops = StringBuffer();
  void text(double x, double y, String str, {double size = 10, bool bold = false}) {
    final font = bold ? '/F2' : '/F1';
    ops.writeln('BT $font $size Tf 1 0 0 1 ${x.toStringAsFixed(1)} ${y.toStringAsFixed(1)} Tm (${safe(str)}) Tj ET');
  }

  void line(double x1, double y1, double x2, double y2) {
    ops.writeln('0.85 0.85 0.83 RG 0.7 w ${x1.toStringAsFixed(1)} ${y1.toStringAsFixed(1)} m ${x2.toStringAsFixed(1)} ${y2.toStringAsFixed(1)} l S');
  }

  // Header band
  ops.writeln('0.188 0.314 0.184 rg 0 742 595 100 re f');
  ops.writeln('1 1 1 rg');
  text(42, 800, brandName.toUpperCase(), size: 22, bold: true);
  text(42, 780, 'TAX INVOICE / ORDER SUMMARY', size: 10);
  text(415, 800, 'INVOICE', size: 18, bold: true);
  text(415, 780, '${order['orderNumber'] ?? ''}', size: 11);
  ops.writeln('0.07 0.07 0.07 rg');

  var y = 710.0;
  text(42, y, 'Order Date: ${order['createdAt']?.toString().split('T').first ?? '-'}', size: 9.5);
  text(42, y - 15, 'Order Status: ${(order['status'] ?? '').toString().toUpperCase()}', size: 9.5, bold: true);
  text(310, y, 'Payment Method: ${(pay['method'] ?? 'cod').toString().toUpperCase()}', size: 9.5);
  text(310, y - 15, 'Payment Status: ${(pay['status'] ?? 'pending').toString().toUpperCase()}', size: 9.5, bold: true);

  y -= 42;
  line(42, y, 553, y);
  y -= 18;

  text(42, y, 'BILL / SHIP TO', size: 9, bold: true);
  text(42, y - 14, '${addr['recipientName'] ?? ''}', size: 10, bold: true);
  text(42, y - 28, '${addr['line1'] ?? ''}${addr['line2'] != null && addr['line2'].toString().isNotEmpty ? ', ${addr['line2']}' : ''}', size: 9.5);
  text(42, y - 42, '${addr['city'] ?? ''}, ${addr['state'] ?? ''} ${addr['postalCode'] ?? ''}', size: 9.5);
  text(42, y - 56, '${addr['country'] ?? ''}  |  Phone: ${addr['phone'] ?? ''}', size: 9.5);

  if (ship != null) {
    text(310, y, 'SHIPPING DETAILS', size: 9, bold: true);
    text(310, y - 14, 'Courier: ${ship['carrier'] ?? '-'}', size: 9.5);
    text(310, y - 28, 'Tracking ID: ${ship['trackingNumber'] ?? '-'}', size: 9.5);
    if (ship['estimatedDeliveryAt'] != null) {
      text(310, y - 42, 'Est. Delivery: ${ship['estimatedDeliveryAt'].toString().split(' ').first}', size: 9.5);
    }
    if (ship['deliveredAt'] != null) {
      text(310, y - 56, 'Delivered: ${ship['deliveredAt'].toString().split(' ').first}', size: 9.5);
    }
  }

  y -= 82;
  ops.writeln('0.95 0.95 0.93 rg 42 ${y - 6} 511 22 re f');
  ops.writeln('0.07 0.07 0.07 rg');
  text(48, y + 1, 'ITEM / SKU', size: 8.5, bold: true);
  text(290, y + 1, 'VARIANT', size: 8.5, bold: true);
  text(385, y + 1, 'QTY', size: 8.5, bold: true);
  text(425, y + 1, 'UNIT', size: 8.5, bold: true);
  text(490, y + 1, 'TOTAL', size: 8.5, bold: true);

  y -= 24;
  for (final it in items) {
    if (y < 140) break; // keep single-page layout crisp
    final name = '${it['productName'] ?? ''}';
    final shortName = name.length > 36 ? '${name.substring(0, 33)}...' : name;
    text(48, y, shortName, size: 9.5, bold: true);
    text(48, y - 11, 'SKU: ${it['sku'] ?? ''}', size: 7.5);
    text(290, y, '${it['size'] ?? ''} / ${it['colour'] ?? ''}', size: 8.5);
    text(390, y, '${it['quantity'] ?? 1}', size: 9.5);
    text(420, y, fmtMoney(it['unitPrice']), size: 8.5);
    text(485, y, fmtMoney(it['lineTotal']), size: 9, bold: true);
    y -= 28;
    line(42, y + 10, 553, y + 10);
  }

  y -= 10;
  text(380, y, 'Subtotal:', size: 9.5);
  text(475, y, fmtMoney(order['subtotal']), size: 9.5);
  y -= 16;
  text(380, y, 'Shipping:', size: 9.5);
  text(475, y, fmtMoney(order['shippingFee']), size: 9.5);
  if ((double.tryParse('${order['discountAmount'] ?? 0}') ?? 0) > 0) {
    y -= 16;
    text(380, y, 'Discount:', size: 9.5);
    text(475, y, '-${fmtMoney(order['discountAmount'])}', size: 9.5);
  }
  y -= 22;
  line(375, y + 14, 553, y + 14);
  text(380, y, 'Grand Total:', size: 11, bold: true);
  text(470, y, fmtMoney(order['totalAmount']), size: 11, bold: true);

  text(42, 48, 'Thank you for shopping with $brandName. This is a system-generated invoice.', size: 8.5);

  final streamContent = ops.toString();
  final streamBytes = latin1.encode(streamContent);

  final objects = <String>[
    '1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n',
    '2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n',
    '3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 4 0 R /F2 5 0 R >> >> /Contents 6 0 R >> endobj\n',
    '4 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> endobj\n',
    '5 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >> endobj\n',
    '6 0 obj << /Length ${streamBytes.length} >>\nstream\n$streamContent\nendstream\nendobj\n',
  ];

  final out = BytesBuilder(copy: false);
  out.add(latin1.encode('%PDF-1.4\n'));
  final offsets = <int>[0];
  for (final obj in objects) {
    offsets.add(out.length);
    out.add(latin1.encode(obj));
  }
  final xrefPos = out.length;
  out.add(latin1.encode('xref\n0 ${objects.length + 1}\n'));
  out.add(latin1.encode('0000000000 65535 f \n'));
  for (var i = 1; i < offsets.length; i++) {
    out.add(latin1.encode('${offsets[i].toString().padLeft(10, '0')} 00000 n \n'));
  }
  out.add(
    latin1.encode(
      'trailer << /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n$xrefPos\n%%EOF\n',
    ),
  );
  return out.takeBytes();
}
