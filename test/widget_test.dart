import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:visual/main.dart';
import 'package:visual/models/catalog.dart';

void main() {
  testWidgets('Shows empty state when no API products are loaded',
      (WidgetTester tester) async {
    await tester.pumpWidget(const HollinApp(enableLiveSync: false));
    await tester.pumpAndSettle();

    expect(find.text('Hollin'), findsOneWidget);
    expect(find.text('No products available yet.'), findsOneWidget);
  });

  testWidgets('Renders dresses and watches loaded from API config and navigates',
      (WidgetTester tester) async {
    final apiConfig = StorefrontConfig.fromJson({
      'version': 3,
      'brand': {'name': 'Hollin', 'currencySymbol': '\$'},
      'promoBanner': {
        'visible': true,
        'title': 'New season edit',
        'subtitle': 'Dresses & watches',
        'buttonText': 'Shop now',
        'targetCategoryId': 'dresses',
      },
      'categories': [
        {
          'id': 'dresses',
          'name': 'Dresses',
          'count': 1,
          'imagePath': 'assets/images/knit_sweater.jpg',
          'cardColor': '#F7CFD6',
        },
        {
          'id': 'watches',
          'name': 'Watches',
          'count': 1,
          'imagePath': 'assets/images/field_watch.jpg',
          'cardColor': '#ECEDEF',
        },
      ],
      'products': [
        {
          'id': 'linen-midi-dress',
          'name': 'Linen midi dress',
          'price': 118.5,
          'categoryId': 'dresses',
          'imagePath': 'assets/images/knit_sweater.jpg',
          'cardColor': '#CFD8C0',
          'inNewIn': true,
          'inBestSellers': true,
          'sizes': ['S', 'M'],
          'colours': ['Sage'],
          'totalStock': 12,
          'inStock': true,
        },
        {
          'id': 'field-watch',
          'name': 'Field watch',
          'price': 180,
          'categoryId': 'watches',
          'imagePath': 'assets/images/field_watch.jpg',
          'cardColor': '#ECEDEF',
          'inNewIn': false,
          'inBestSellers': true,
          'sizes': ['38mm'],
          'colours': ['Vermilion'],
          'totalStock': 20,
          'inStock': true,
        },
      ],
    });

    await tester.pumpWidget(
      HollinApp(enableLiveSync: false, initialConfig: apiConfig),
    );
    await tester.pumpAndSettle();

    expect(find.text('Linen midi dress'), findsWidgets);
    expect(find.text('\$118.50'), findsWidgets);

    await tester.tap(find.byIcon(Icons.storefront_outlined));
    await tester.pumpAndSettle();

    expect(find.text('Dresses'), findsOneWidget);
    expect(find.text('Watches'), findsOneWidget);

    await tester.tap(find.text('Watches'));
    await tester.pumpAndSettle();

    expect(find.text('Field watch'), findsOneWidget);
    expect(find.text('\$180'), findsOneWidget);
  });

  test('formatCurrencyAmount formats whole and decimal prices cleanly', () {
    expect(formatCurrencyAmount(180, '\$'), '\$180');
    expect(formatCurrencyAmount(148.5, '\$'), '\$148.50');
    expect(formatCurrencyAmount(199.99, '₹'), '₹199.99');
  });
}
