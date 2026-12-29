import 'package:material_ui/material_ui.dart';

import '../models/catalog.dart';
import '../state/store_controller.dart';
import 'smart_product_image.dart';

/// Opens a crisp bottom sheet displaying full product details, size picker,
/// wishlist toggle, and add-to-bag button.
Future<void> showProductDetailSheet({
  required BuildContext context,
  required Product product,
  required StoreController store,
  required VoidCallback onAddedWithFeedback,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _ProductDetailSheet(
      product: product,
      store: store,
      onAddedWithFeedback: onAddedWithFeedback,
    ),
  );
}

class _ProductDetailSheet extends StatefulWidget {
  const _ProductDetailSheet({
    required this.product,
    required this.store,
    required this.onAddedWithFeedback,
  });

  final Product product;
  final StoreController store;
  final VoidCallback onAddedWithFeedback;

  @override
  State<_ProductDetailSheet> createState() => _ProductDetailSheetState();
}

class _ProductDetailSheetState extends State<_ProductDetailSheet> {
  late String _selectedSize;

  @override
  void initState() {
    super.initState();
    _selectedSize = widget.product.sizes.first;
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.product;
    final store = widget.store;
    final t = store.theme;
    final cur = store.currency;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      decoration: BoxDecoration(
        color: t.canvas,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.black12,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(24),
                        child: AspectRatio(
                          aspectRatio: 1.05,
                          child: Container(
                            color: p.cardColor,
                            child: SmartProductImage(
                              path: p.imagePath,
                              isDarkCard: p.isDarkCard,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 12,
                        right: 12,
                        child: ListenableBuilder(
                          listenable: store,
                          builder: (_, _) {
                            final saved = store.isSaved(p.id);
                            return GestureDetector(
                              onTap: () => store.toggleSaved(p.id),
                              child: Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.white.withValues(alpha: 0.94),
                                ),
                                child: Icon(
                                  saved
                                      ? Icons.favorite_rounded
                                      : Icons.favorite_border_rounded,
                                  color: saved ? t.vermilion : t.ink,
                                  size: 20,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p.name,
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.5,
                                color: t.ink,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              p.material,
                              style: TextStyle(fontSize: 13, color: t.muted),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        p.priceWith(cur),
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: t.ink,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    p.description,
                    style: const TextStyle(
                      fontSize: 14.5,
                      height: 1.5,
                      color: Color(0xFF444444),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Select option',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: t.ink,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final size in p.sizes)
                        GestureDetector(
                          onTap: () => setState(() => _selectedSize = size),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: size == _selectedSize
                                  ? t.ink
                                  : t.subtleSurface,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              size,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: size == _selectedSize
                                    ? Colors.white
                                    : t.ink,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: t.vermilion,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      onPressed: () {
                        store.addToBag(p, size: _selectedSize);
                        widget.onAddedWithFeedback();
                        Navigator.of(context).pop();
                      },
                      child: Text(
                        'Add to bag  ·  ${p.priceWith(cur)}',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens the Shopping Bag sheet showing live cart items, quantity steppers,
/// free-shipping meter, subtotal, and checkout confirmation.
Future<void> showBagSheet({
  required BuildContext context,
  required StoreController store,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _BagSheet(store: store),
  );
}

class _BagSheet extends StatelessWidget {
  const _BagSheet({required this.store});

  final StoreController store;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final t = store.theme;
        final cur = store.currency;
        final threshold = store.brand.freeShippingThreshold;
        final items = store.cart;
        final freeShipProgress = threshold <= 0
            ? 1.0
            : (store.subtotal / threshold).clamp(0.0, 1.0);
        final remaining = (threshold - store.subtotal).clamp(0, threshold);

        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.84,
          ),
          decoration: BoxDecoration(
            color: t.canvas,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.black12,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Your bag (${store.totalBagCount})',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                        color: t.ink,
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, size: 22),
                    ),
                  ],
                ),
              ),
              if (items.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 32, 24, 48),
                  child: Column(
                    children: [
                      Container(
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: t.subtleSurface,
                        ),
                        child: Icon(
                          Icons.shopping_bag_outlined,
                          size: 30,
                          color: t.muted,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Your bag is empty',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: t.ink,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Tap + on any piece to drop it right in.',
                        style: TextStyle(fontSize: 13.5, color: t.muted),
                      ),
                    ],
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        remaining == 0
                            ? 'You unlocked free express shipping.'
                            : 'Add $cur$remaining more for free express shipping.',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: t.muted,
                        ),
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: freeShipProgress,
                          minHeight: 5,
                          backgroundColor: t.subtleSurface,
                          color: t.vermilion,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 8,
                    ),
                    itemCount: items.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 20, color: AppColors.hairline),
                    itemBuilder: (context, index) {
                      final entry = items[index];
                      return Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: Container(
                              width: 68,
                              height: 68,
                              color: entry.product.cardColor,
                              child: SmartProductImage(
                                path: entry.product.imagePath,
                                isDarkCard: entry.product.isDarkCard,
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  entry.product.name,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: t.ink,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Option ${entry.size}  ·  ${entry.product.priceWith(cur)}',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: t.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            decoration: BoxDecoration(
                              color: t.subtleSurface,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _QtyButton(
                                  icon: Icons.remove_rounded,
                                  color: t.ink,
                                  onTap: () => store.updateQuantity(entry, -1),
                                ),
                                Padding(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 6),
                                  child: Text(
                                    '${entry.quantity}',
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                _QtyButton(
                                  icon: Icons.add_rounded,
                                  color: t.ink,
                                  onTap: () => store.updateQuantity(entry, 1),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: AppColors.hairline)),
                  ),
                  child: Column(
                    children: [
                      _SummaryRow(
                        label: 'Subtotal',
                        value: '$cur${store.subtotal}',
                        inkColor: t.ink,
                        mutedColor: t.muted,
                      ),
                      const SizedBox(height: 6),
                      _SummaryRow(
                        label: 'Shipping',
                        value: store.shipping == 0
                            ? 'Free'
                            : '$cur${store.shipping}',
                        inkColor: t.ink,
                        mutedColor: t.muted,
                      ),
                      const SizedBox(height: 10),
                      _SummaryRow(
                        label: 'Total',
                        value: '$cur${store.total}',
                        inkColor: t.ink,
                        mutedColor: t.muted,
                        isTotal: true,
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        height: 54,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: t.ink,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                          onPressed: () {
                            final orderTotal = store.total;
                            store.placeOrder();
                            Navigator.of(context).pop();
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                behavior: SnackBarBehavior.floating,
                                backgroundColor: t.ink,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                content: Text(
                                  'Order placed for $cur$orderTotal — synced to backend.',
                                ),
                              ),
                            );
                          },
                          child: const Text(
                            'Checkout',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _QtyButton extends StatelessWidget {
  const _QtyButton({
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.all(7),
        child: Icon(icon, size: 16, color: color),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.label,
    required this.value,
    required this.inkColor,
    required this.mutedColor,
    this.isTotal = false,
  });

  final String label;
  final String value;
  final Color inkColor;
  final Color mutedColor;
  final bool isTotal;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: isTotal ? 15.5 : 13.5,
            fontWeight: isTotal ? FontWeight.w700 : FontWeight.w500,
            color: isTotal ? inkColor : mutedColor,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: isTotal ? 17 : 13.5,
            fontWeight: isTotal ? FontWeight.w700 : FontWeight.w600,
            color: inkColor,
          ),
        ),
      ],
    );
  }
}
