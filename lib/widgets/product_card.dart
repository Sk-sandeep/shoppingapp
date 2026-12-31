import 'package:material_ui/material_ui.dart';

import '../models/catalog.dart';
import 'smart_product_image.dart';

/// Standard rounded product card with colored studio image backdrop,
/// floating top-right `+` / black checkmark `✓` quick-add toggle, title, and price.
class ProductCard extends StatefulWidget {
  const ProductCard({
    super.key,
    required this.product,
    required this.inBag,
    required this.onTapCard,
    required this.onQuickAdd,
    required this.onRemoveFromBag,
    this.currencySymbol = '\$',
    this.inkColor = AppColors.ink,
    this.mutedColor = AppColors.muted,
    this.imageHeight = 176,
    this.width,
  });

  final Product product;
  final bool inBag;
  final VoidCallback onTapCard;
  final Future<void> Function(GlobalKey imageKey) onQuickAdd;
  final VoidCallback onRemoveFromBag;
  final String currencySymbol;
  final Color inkColor;
  final Color mutedColor;
  final double? imageHeight;
  final double? width;

  @override
  State<ProductCard> createState() => _ProductCardState();
}

class _ProductCardState extends State<ProductCard> {
  final GlobalKey _imageKey = GlobalKey();
  bool _pressing = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.product;

    final imageBox = SizedBox(
      height: widget.imageHeight,
      width: double.infinity,
      child: Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              key: _imageKey,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: Container(
                  color: p.cardColor,
                  child: SmartProductImage(
                    path: p.imagePath,
                    isDarkCard: p.isDarkCard,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 10,
            right: 10,
            child: _QuickAddCircle(
              checked: widget.inBag,
              inkColor: widget.inkColor,
              onTap: () {
                if (widget.inBag) {
                  widget.onRemoveFromBag();
                } else {
                  widget.onQuickAdd(_imageKey);
                }
              },
            ),
          ),
        ],
      ),
    );

    return SizedBox(
      width: widget.width,
      child: GestureDetector(
        onTap: widget.onTapCard,
        onTapDown: (_) => setState(() => _pressing = true),
        onTapUp: (_) => setState(() => _pressing = false),
        onTapCancel: () => setState(() => _pressing = false),
        child: AnimatedScale(
          scale: _pressing ? 0.97 : 1.0,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: widget.imageHeight == null
                ? MainAxisSize.max
                : MainAxisSize.min,
            children: [
              if (widget.imageHeight != null)
                imageBox
              else
                Flexible(child: imageBox),
              const SizedBox(height: 10),
              Text(
                p.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: widget.inkColor,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                p.priceWith(widget.currencySymbol),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: widget.mutedColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Full-width featured hero card (deep petrol teal Mushroom lamp card by default).
class FeaturedProductBanner extends StatefulWidget {
  const FeaturedProductBanner({
    super.key,
    required this.product,
    required this.inBag,
    required this.onTapCard,
    required this.onQuickAdd,
    required this.onRemoveFromBag,
    this.currencySymbol = '\$',
    this.inkColor = AppColors.ink,
  });

  final Product product;
  final bool inBag;
  final VoidCallback onTapCard;
  final Future<void> Function(GlobalKey imageKey) onQuickAdd;
  final VoidCallback onRemoveFromBag;
  final String currencySymbol;
  final Color inkColor;

  @override
  State<FeaturedProductBanner> createState() => _FeaturedProductBannerState();
}

class _FeaturedProductBannerState extends State<FeaturedProductBanner> {
  final GlobalKey _imageKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final p = widget.product;

    return GestureDetector(
      onTap: widget.onTapCard,
      child: SizedBox(
        height: 248,
        width: double.infinity,
        child: Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                key: _imageKey,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Container(color: p.cardColor),
                      SmartProductImage(
                        path: p.imagePath,
                        isDarkCard: p.isDarkCard,
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.transparent,
                              Colors.black.withValues(alpha: 0.08),
                              Colors.black.withValues(alpha: 0.42),
                            ],
                            stops: const [0.45, 0.72, 1.0],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 12,
              right: 12,
              child: _QuickAddCircle(
                checked: widget.inBag,
                inkColor: widget.inkColor,
                onTap: () {
                  if (widget.inBag) {
                    widget.onRemoveFromBag();
                  } else {
                    widget.onQuickAdd(_imageKey);
                  }
                },
              ),
            ),
            Positioned(
              left: 18,
              right: 18,
              bottom: 16,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    p.priceWith(widget.currencySymbol),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickAddCircle extends StatelessWidget {
  const _QuickAddCircle({
    required this.checked,
    required this.inkColor,
    required this.onTap,
  });

  final bool checked;
  final Color inkColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = checked ? 'Remove from bag' : 'Add to bag';
    return Semantics(
      button: true,
      toggled: checked,
      label: label,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutBack,
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: checked ? inkColor : Colors.white.withValues(alpha: 0.94),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.12),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              transitionBuilder: (child, anim) => ScaleTransition(
                scale: CurvedAnimation(parent: anim, curve: Curves.easeOutBack),
                child: child,
              ),
              child: Icon(
                checked ? Icons.check_rounded : Icons.add_rounded,
                key: ValueKey<bool>(checked),
                size: 19,
                color: checked ? Colors.white : inkColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
