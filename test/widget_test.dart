import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:visual/main.dart';
import 'package:visual/models/catalog.dart';

void main() {
  testWidgets('Hollin shopping app renders and switches tabs cleanly',
      (WidgetTester tester) async {
    await tester.pumpWidget(const HollinApp(enableLiveSync: false));
    await tester.pumpAndSettle();

    expect(find.text('Hollin'), findsOneWidget);
    expect(find.text('New in'), findsOneWidget);
    expect(find.text('Puffer jackets'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.storefront_outlined));
    await tester.pumpAndSettle();

    expect(find.text('Menu'), findsWidgets);
    expect(find.text('Watches'), findsOneWidget);
    expect(find.text('Lighting'), findsOneWidget);

    await tester.tap(find.text('Watches'));
    await tester.pumpAndSettle();

    expect(find.text('Field watch'), findsOneWidget);
  });

  test('StorefrontConfig parses backend JSON overrides cleanly', () {
    final cfg = StorefrontConfig.fromJson({
      'version': 7,
      'brand': {
        'name': 'Nova Studio',
        'currencySymbol': '₹',
        'freeShippingThreshold': 999,
        'shippingFee': 49,
      },
      'theme': {
        'vermilion': '#123456',
        'showDesktopFrame': false,
      },
      'promoBanner': {
        'visible': false,
        'title': 'Monsoon Edit',
      },
      'sections': {
        'newInTitle': 'Just dropped',
        'featuredProductId': 'puffer-jacket',
      },
      'products': [
        {
          'id': 'puffer-jacket',
          'name': 'Cobalt Parka',
          'price': 4999,
          'categoryId': 'outerwear',
          'imagePath': 'https://example.com/parka.jpg',
          'cardColor': '#FF5500',
          'inNewIn': true,
          'inBestSellers': true,
        }
      ],
    });

    expect(cfg.version, 7);
    expect(cfg.brand.name, 'Nova Studio');
    expect(cfg.brand.currencySymbol, '₹');
    expect(cfg.theme.showDesktopFrame, false);
    expect(cfg.promoBanner.visible, false);
    expect(cfg.sections.newInTitle, 'Just dropped');
    expect(cfg.featured.name, 'Cobalt Parka');
    expect(cfg.products.first.priceWith('₹'), '₹4999');
  });
}
