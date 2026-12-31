import 'package:material_ui/material_ui.dart';

import '../models/catalog.dart';
import '../state/store_controller.dart';
import 'auth_sheets.dart';
import 'order_sheets.dart';
import 'smart_product_image.dart';

/// Opens a crisp bottom sheet displaying full product details, live gallery
/// images, live variant stock (size & colour), wishlist toggle, and add-to-bag.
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
  String? _selectedColour;
  int _activeImageIndex = 0;

  bool _loadingDetails = false;
  String? _stockError;
  List<ProductImage> _images = const [];
  List<ProductVariant> _variants = const [];
  int _totalStock = 0;

  @override
  void initState() {
    super.initState();
    _selectedSize = widget.product.sizes.first;
    _selectedColour = widget.product.colours.isNotEmpty
        ? widget.product.colours.first
        : null;
    _images = widget.product.images;
    _variants = widget.product.variants;
    _totalStock = widget.product.totalStock;
    _refreshLiveDetails();
  }

  Future<void> _refreshLiveDetails() async {
    if (!widget.store.enableLiveSync) return;
    setState(() {
      _loadingDetails = true;
      _stockError = null;
    });
    try {
      final results = await Future.wait([
        widget.store.loadProductStock(widget.product.id),
        widget.store.loadProductImages(widget.product.id),
      ]);
      if (!mounted) return;
      final stock = results[0] as ProductStock?;
      final images = results[1] as List<ProductImage>;
      setState(() {
        if (stock != null) {
          _variants = stock.variants;
          _totalStock = stock.totalStock;
        }
        if (images.isNotEmpty) {
          _images = images;
          if (_activeImageIndex >= _images.length) _activeImageIndex = 0;
        }
        _loadingDetails = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingDetails = false;
        _stockError = 'Could not refresh live stock.';
      });
    }
  }

  ProductVariant? get _selectedVariant {
    if (_variants.isEmpty) return null;
    for (final v in _variants) {
      if (v.size == _selectedSize &&
          (_selectedColour == null || v.colour == _selectedColour)) {
        return v;
      }
    }
    for (final v in _variants) {
      if (v.size == _selectedSize) return v;
    }
    return _variants.first;
  }

  List<String> get _colours {
    if (_variants.isEmpty) return widget.product.colours;
    return _variants
        .map((v) => v.colour)
        .where((c) => c.isNotEmpty)
        .toSet()
        .toList();
  }

  List<String> get _sizes {
    if (_variants.isEmpty) return widget.product.sizes;
    return _variants
        .map((v) => v.size)
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.product;
    final store = widget.store;
    final t = store.theme;
    final cur = store.currency;
    final variant = _selectedVariant;
    final displayPrice = variant?.price ?? p.price;
    final availableQty = variant?.stockQty ?? _totalStock;
    final canAdd = _variants.isEmpty ? p.inStock : (variant?.inStock ?? false);
    final activeImageUrl = _images.isNotEmpty
        ? _images[_activeImageIndex].imageUrl
        : p.imagePath;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.90,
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
              padding: EdgeInsets.fromLTRB(
                20,
                16,
                20,
                24 + MediaQuery.viewPaddingOf(context).bottom,
              ),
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
                              path: activeImageUrl,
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
                            final label = saved
                                ? 'Remove from saved'
                                : 'Save product';
                            return Semantics(
                              button: true,
                              toggled: saved,
                              label: label,
                              child: Tooltip(
                                message: label,
                                excludeFromSemantics: true,
                                child: GestureDetector(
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
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                  if (_images.length > 1) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 56,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _images.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (context, idx) {
                          final selected = idx == _activeImageIndex;
                          return GestureDetector(
                            onTap: () => setState(() => _activeImageIndex = idx),
                            child: Container(
                              width: 56,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: selected ? t.ink : Colors.transparent,
                                  width: 2,
                                ),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: SmartProductImage(
                                  path: _images[idx].imageUrl,
                                  isDarkCard: p.isDarkCard,
                                  cacheWidth: 168,
                                  cacheHeight: 168,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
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
                        formatCurrencyAmount(displayPrice, cur),
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: t.ink,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      if (_loadingDetails)
                        const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 1.8),
                        )
                      else
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: canAdd
                                ? const Color(0xFF1DB954)
                                : t.vermilion,
                          ),
                        ),
                      const SizedBox(width: 7),
                      Text(
                        _stockError ??
                            (canAdd
                                ? (availableQty > 0
                                    ? '$availableQty in stock'
                                    : 'In stock')
                                : 'Out of stock'),
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: canAdd ? t.ink : t.vermilion,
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
                  if (_colours.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    Text(
                      'Colour',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: t.ink,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final colour in _colours)
                          GestureDetector(
                            onTap: () =>
                                setState(() => _selectedColour = colour),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: colour == _selectedColour
                                    ? t.ink
                                    : t.subtleSurface,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                colour,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: colour == _selectedColour
                                      ? Colors.white
                                      : t.ink,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 18),
                  Text(
                    'Select size',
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
                      for (final size in _sizes)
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
                        backgroundColor: canAdd ? t.vermilion : t.muted,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      onPressed: canAdd
                          ? () async {
                              final ok = await store.addToBag(
                                p,
                                variantId: variant?.id,
                                size: _selectedSize,
                                colour: _selectedColour,
                                unitPrice: displayPrice,
                              );
                              if (!context.mounted) return;
                              if (ok) {
                                widget.onAddedWithFeedback();
                                Navigator.of(context).pop();
                              } else {
                                final err = store.consumeLastActionError();
                                if (err != null) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      behavior: SnackBarBehavior.floating,
                                      backgroundColor: t.ink,
                                      content: Text(err),
                                    ),
                                  );
                                }
                              }
                            }
                          : null,
                      child: Text(
                        canAdd
                            ? 'Add to bag  ·  ${formatCurrencyAmount(displayPrice, cur)}'
                            : 'Out of stock',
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
  final parentContext = context;
  return showModalBottomSheet<void>(
    context: parentContext,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _BagSheet(store: store, parentContext: parentContext),
  );
}

class _BagSheet extends StatelessWidget {
  const _BagSheet({
    required this.store,
    required this.parentContext,
  });

  final StoreController store;
  final BuildContext parentContext;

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
        final remaining = (threshold - store.subtotal).clamp(0.0, threshold);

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
                      tooltip: 'Close bag',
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
                            : 'Add ${formatCurrencyAmount(remaining, cur)} more for free express shipping.',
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
                      final detail = entry.colour == null
                          ? 'Size ${entry.size}'
                          : '${entry.size} · ${entry.colour}';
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
                                cacheWidth: 204,
                                cacheHeight: 204,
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
                                  '$detail  ·  ${formatCurrencyAmount(entry.effectivePrice, cur)}',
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
                                  semanticLabel: 'Decrease quantity',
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
                                  semanticLabel: 'Increase quantity',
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
                  padding: EdgeInsets.fromLTRB(
                    20,
                    14,
                    20,
                    24 + MediaQuery.viewPaddingOf(context).bottom,
                  ),
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: AppColors.hairline)),
                  ),
                  child: Column(
                    children: [
                      _SummaryRow(
                        label: 'Subtotal',
                        value: formatCurrencyAmount(store.subtotal, cur),
                        inkColor: t.ink,
                        mutedColor: t.muted,
                      ),
                      const SizedBox(height: 6),
                      _SummaryRow(
                        label: 'Shipping',
                        value: store.shipping == 0
                            ? 'Free'
                            : formatCurrencyAmount(store.shipping, cur),
                        inkColor: t.ink,
                        mutedColor: t.muted,
                      ),
                      const SizedBox(height: 10),
                      _SummaryRow(
                        label: 'Total',
                        value: formatCurrencyAmount(store.total, cur),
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
                            final hostContext = parentContext;
                            Navigator.of(context).pop();
                            if (!hostContext.mounted) return;
                            if (!store.isAuthenticated) {
                              showAuthSheet(context: hostContext, store: store);
                              return;
                            }
                            showCheckoutSheet(
                              context: hostContext,
                              store: store,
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
    required this.semanticLabel,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: Tooltip(
        message: semanticLabel,
        excludeFromSemantics: true,
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Padding(
            padding: const EdgeInsets.all(7),
            child: Icon(icon, size: 16, color: color),
          ),
        ),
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
