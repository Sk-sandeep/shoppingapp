import 'dart:convert';
import 'dart:typed_data';

/// Minimal, dependency-free PDF 1.4 generator for Hollin Analytics Reports.
Uint8List buildAnalyticsPdf({
  required Map<String, dynamic> report,
  String brandName = 'Hollin',
}) {
  String safe(Object? v) {
    final s = (v ?? '').toString();
    return s
        .replaceAll('₹', 'INR ')
        .replaceAll(RegExp(r'[^\x20-\x7E]'), ' ')
        .replaceAll(r'\', r'\\')
        .replaceAll('(', r'\(')
        .replaceAll(')', r'\)');
  }

  final dr = report['dateRange'] as Map<String, dynamic>? ?? const {};
  final kpis = report['kpis'] as Map<String, dynamic>? ?? const {};
  final breakdowns = report['breakdowns'] as Map<String, dynamic>? ?? const {};
  final inv = breakdowns['inventoryValuation'] as Map<String, dynamic>? ?? const {};

  final ops = StringBuffer();
  void text(double x, double y, String str, {double size = 9.5, bool bold = false}) {
    final font = bold ? '/F2' : '/F1';
    ops.writeln('BT $font $size Tf 1 0 0 1 ${x.toStringAsFixed(1)} ${y.toStringAsFixed(1)} Tm (${safe(str)}) Tj ET');
  }

  void line(double x1, double y1, double x2, double y2) {
    ops.writeln('0.85 0.85 0.83 RG 0.7 w ${x1.toStringAsFixed(1)} ${y1.toStringAsFixed(1)} m ${x2.toStringAsFixed(1)} ${y2.toStringAsFixed(1)} l S');
  }

  // Header band (Hollin forest green #30502f)
  ops.writeln('0.188 0.314 0.184 rg 0 755 595 87 re f');
  ops.writeln('1 1 1 rg');
  text(40, 805, '${brandName.toUpperCase()} ANALYTICS REPORT', size: 18, bold: true);
  text(40, 783, 'Period: ${dr['label'] ?? ''} (${dr['startDate'] ?? ''} to ${dr['endDate'] ?? ''})', size: 9.5);
  ops.writeln('0.07 0.07 0.07 rg');

  var y = 730.0;
  text(40, y, 'KEY PERFORMANCE INDICATORS', size: 10, bold: true);
  y -= 16;
  line(40, y + 6, 555, y + 6);
  text(42, y - 6, 'Metric', size: 8.5, bold: true);
  text(250, y - 6, 'Current', size: 8.5, bold: true);
  text(360, y - 6, 'Previous', size: 8.5, bold: true);
  text(470, y - 6, 'Change', size: 8.5, bold: true);
  y -= 20;

  for (final entry in kpis.entries) {
    final m = entry.value as Map<String, dynamic>? ?? const {};
    final chg = m['changePct'] == null ? 'N/A' : '${m['changePct']}%';
    text(42, y, entry.key, size: 8.5);
    text(250, y, '${m['value'] ?? 0}', size: 8.5, bold: true);
    text(360, y, '${m['previous'] ?? 0}', size: 8.5);
    text(470, y, chg, size: 8.5);
    y -= 15;
  }

  y -= 14;
  text(40, y, 'INVENTORY VALUATION', size: 10, bold: true);
  y -= 15;
  text(42, y, 'Active Units: ${inv['totalUnits'] ?? 0}   |   Retail Value: INR ${inv['retailValue'] ?? 0}', size: 8.5);
  y -= 14;
  text(
    42,
    y,
    inv['hasCostData'] == true
        ? 'Cost Value: INR ${inv['costValue']}   |   Est. Margin: ${inv['estimatedMargin'] ?? 0}%'
        : 'Cost Value: Not available (no cost_price recorded yet)',
    size: 8.5,
  );

  y -= 24;
  text(40, y, 'CATEGORY PERFORMANCE', size: 10, bold: true);
  y -= 14;
  line(40, y + 4, 555, y + 4);
  for (final c in (breakdowns['categoryPerformance'] as List? ?? const []).take(8)) {
    if (y < 90) break;
    if (c is Map) {
      text(42, y - 6, '${c['name'] ?? ''}', size: 8.5, bold: true);
      text(260, y - 6, 'Units: ${c['unitsSold'] ?? 0}', size: 8.5);
      text(390, y - 6, 'Revenue: INR ${c['revenue'] ?? 0}', size: 8.5);
      y -= 15;
    }
  }

  y -= 16;
  if (y > 120) {
    text(40, y, 'BEST-SELLING PRODUCTS', size: 10, bold: true);
    y -= 14;
    line(40, y + 4, 555, y + 4);
    for (final p in (breakdowns['bestSellingProducts'] as List? ?? const []).take(6)) {
      if (y < 60) break;
      if (p is Map) {
        final name = '${p['name'] ?? ''}';
        text(42, y - 6, name.length > 36 ? '${name.substring(0, 33)}...' : name, size: 8.5);
        text(320, y - 6, 'Units: ${p['unitsSold'] ?? 0}', size: 8.5);
        text(420, y - 6, 'INR ${p['revenue'] ?? 0}', size: 8.5, bold: true);
        y -= 15;
      }
    }
  }

  final streamStr = ops.toString();
  final streamBytes = latin1.encode(streamStr);

  final objs = <String>[
    '1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n',
    '2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n',
    '3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 4 0 R /F2 5 0 R >> >> /Contents 6 0 R >> endobj\n',
    '4 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> endobj\n',
    '5 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >> endobj\n',
    '6 0 obj << /Length ${streamBytes.length} >>\nstream\n${latin1.decode(streamBytes)}endstream\nendobj\n',
  ];

  final out = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  for (final obj in objs) {
    offsets.add(out.length);
    out.write(obj);
  }
  final xrefOffset = out.length;
  out.writeln('xref');
  out.writeln('0 ${objs.length + 1}');
  out.writeln('0000000000 65535 f ');
  for (var i = 1; i < offsets.length; i++) {
    out.writeln('${offsets[i].toString().padLeft(10, '0')} 00000 n ');
  }
  out.writeln('trailer << /Size ${objs.length + 1} /Root 1 0 R >>');
  out.writeln('startxref');
  out.writeln('$xrefOffset');
  out.write('%%EOF');
  return Uint8List.fromList(latin1.encode(out.toString()));
}
