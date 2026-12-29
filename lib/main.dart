import 'package:material_ui/material_ui.dart';

import 'models/catalog.dart';
import 'state/store_controller.dart';
import 'widgets/floating_nav_bar.dart';
import 'widgets/genie_fly_overlay.dart';
import 'widgets/product_card.dart';
import 'widgets/product_sheets.dart';
import 'widgets/smart_product_image.dart';

void main() {
  runApp(const HollinApp());
}

class HollinApp extends StatefulWidget {
  const HollinApp({
    super.key,
    this.enableLiveSync = true,
  });

  final bool enableLiveSync;

  @override
  State<HollinApp> createState() => _HollinAppState();
}

class _HollinAppState extends State<HollinApp> {
  late final StoreController _store;

  @override
  void initState() {
    super.initState();
    _store = StoreController(enableLiveSync: widget.enableLiveSync);
  }

  @override
  void dispose() {
    _store.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _store,
      builder: (context, _) {
        final t = _store.theme;
        return MaterialApp(
          title: _store.brand.name,
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            useMaterial3: true,
            scaffoldBackgroundColor: t.canvas,
            colorScheme: ColorScheme.fromSeed(
              seedColor: t.vermilion,
              surface: t.canvas,
            ),
            fontFamily: 'Roboto',
          ),
          home: _ResponsiveShowcaseFrame(
            showFrame: t.showDesktopFrame,
            backdropColor: t.desktopBackdrop,
            canvasColor: t.canvas,
            child: StorefrontShell(store: _store),
          ),
        );
      },
    );
  }
}

/// On desktop/wide browsers, presents the app in a crisp mobile showcase frame
/// (toggleable live from the backend admin panel); full-bleed on narrow screens.
class _ResponsiveShowcaseFrame extends StatelessWidget {
  const _ResponsiveShowcaseFrame({
    required this.showFrame,
    required this.backdropColor,
    required this.canvasColor,
    required this.child,
  });

  final bool showFrame;
  final Color backdropColor;
  final Color canvasColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth > 540;
        if (!isWide || !showFrame) return child;

        final frameHeight = (constraints.maxHeight - 40).clamp(620.0, 860.0);
        return Scaffold(
          backgroundColor: backdropColor,
          body: Center(
            child: Container(
              width: 412,
              height: frameHeight,
              decoration: BoxDecoration(
                color: canvasColor,
                borderRadius: BorderRadius.circular(42),
                border: Border.all(
                  color: const Color(0xFF1E1E1E),
                  width: 8,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.16),
                    blurRadius: 48,
                    offset: const Offset(0, 24),
                  ),
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(34),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}

class StorefrontShell extends StatefulWidget {
  const StorefrontShell({super.key, required this.store});

  final StoreController store;

  @override
  State<StorefrontShell> createState() => _StorefrontShellState();
}

class _StorefrontShellState extends State<StorefrontShell>
    with SingleTickerProviderStateMixin {
  final GlobalKey _bagKey = GlobalKey();
  late final AnimationController _bagBounceController;

  bool _searchOpen = false;
  final TextEditingController _searchController = TextEditingController();

  StoreController get _store => widget.store;

  @override
  void initState() {
    super.initState();
    _bagBounceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
  }

  @override
  void dispose() {
    _bagBounceController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _triggerBagBounce() {
    _bagBounceController.forward(from: 0.0);
  }

  Future<void> _handleQuickAdd(Product product, GlobalKey imageKey) async {
    await launchGenieFlyToBag(
      context: context,
      sourceKey: imageKey,
      targetKey: _bagKey,
      fallbackTint: product.cardColor,
      onArrived: () {
        if (!mounted) return;
        _store.addToBag(product);
        _triggerBagBounce();
      },
    );
  }

  void _openProductDetail(Product product) {
    showProductDetailSheet(
      context: context,
      product: product,
      store: _store,
      onAddedWithFeedback: _triggerBagBounce,
    );
  }

  Future<void> _showServerSettingsDialog() async {
    final controller = TextEditingController(text: _store.serverUrl);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Backend server URL'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            hintText: 'http://localhost:8080',
            helperText: 'Android emulator: http://10.0.2.2:8080',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('Connect'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (updated != null && mounted) {
      final ok = await _store.updateServerUrl(updated);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            ok
                ? 'Connected to ${_store.serverUrl} (v${_store.config.version})'
                : 'Could not reach ${_store.serverUrl} — using cached defaults.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _store,
      builder: (context, _) {
        final t = _store.theme;
        return Scaffold(
          backgroundColor: t.canvas,
          body: Stack(
            children: [
              Positioned.fill(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: child,
                  ),
                  child: _buildCurrentTab(),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 112,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          t.canvas.withValues(alpha: 0.0),
                          t.canvas.withValues(alpha: 0.72),
                          t.canvas.withValues(alpha: 0.94),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 18,
                child: SafeArea(
                  top: false,
                  child: FloatingNavBar(
                    activeIndex: _store.tabIndex,
                    onSelectTab: _store.setTab,
                    bagCount: _store.totalBagCount,
                    bagKey: _bagKey,
                    bagBounce: _bagBounceController,
                    accentColor: t.vermilion,
                    inkColor: t.ink,
                    onTapBag: () => showBagSheet(
                      context: context,
                      store: _store,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCurrentTab() {
    switch (_store.tabIndex) {
      case 0:
        return _buildHomeTab();
      case 1:
        return _buildMenuTab();
      case 2:
        return _buildSavedTab();
      default:
        return _buildProfileTab();
    }
  }

  Widget _buildHomeTab() {
    final cfg = _store.config;
    final t = cfg.theme;
    final b = cfg.brand;
    final s = cfg.sections;
    final promo = cfg.promoBanner;

    final query = _store.searchQuery.trim().toLowerCase();
    final filtered = query.isEmpty
        ? null
        : cfg.products
            .where((p) =>
                p.name.toLowerCase().contains(query) ||
                p.categoryId.toLowerCase().contains(query))
            .toList();

    return SafeArea(
      key: const ValueKey('tab-home'),
      bottom: false,
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                b.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -1.1,
                                  color: t.ink,
                                ),
                              ),
                            ),
                            if (_store.isConnected) ...[
                              const SizedBox(width: 8),
                              Container(
                                width: 8,
                                height: 8,
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Color(0xFF1DB954),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      GestureDetector(
                        onTap: () {
                          setState(() {
                            _searchOpen = !_searchOpen;
                            if (!_searchOpen) {
                              _searchController.clear();
                              _store.setSearchQuery('');
                            }
                          });
                        },
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: t.subtleSurface,
                          ),
                          child: Icon(
                            _searchOpen
                                ? Icons.close_rounded
                                : Icons.search_rounded,
                            size: 20,
                            color: t.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    child: _searchOpen
                        ? Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: TextField(
                              controller: _searchController,
                              autofocus: true,
                              onChanged: _store.setSearchQuery,
                              decoration: InputDecoration(
                                hintText: b.searchHint,
                                hintStyle: TextStyle(
                                  fontSize: 14,
                                  color: t.muted,
                                ),
                                prefixIcon: Icon(
                                  Icons.search_rounded,
                                  size: 19,
                                  color: t.muted,
                                ),
                                filled: true,
                                fillColor: t.subtleSurface,
                                contentPadding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(999),
                                  borderSide: BorderSide.none,
                                ),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ),
          if (filtered != null)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 120),
              sliver: filtered.isEmpty
                  ? SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 48),
                        child: Center(
                          child: Text(
                            'No matching pieces found.',
                            style: TextStyle(color: t.muted),
                          ),
                        ),
                      ),
                    )
                  : _buildProductGridSliver(filtered),
            )
          else ...[
            if (promo.visible)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
                sliver: SliverToBoxAdapter(
                  child: _PromoBanner(
                    promo: promo,
                    inkColor: t.ink,
                    onShopNow: () => _store.openCategory(promo.targetCategoryId),
                  ),
                ),
              ),
            if (s.showNewIn) ...[
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverToBoxAdapter(
                  child: _SectionHeader(
                    title: s.newInTitle,
                    inkColor: t.ink,
                    accentColor: t.vermilion,
                    onSeeAll: () => _store.setTab(1),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 248,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
                    itemCount: cfg.newIn.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (context, i) {
                      final product = cfg.newIn[i];
                      return ProductCard(
                        width: 170,
                        imageHeight: 176,
                        product: product,
                        inBag: _store.isInBag(product.id),
                        currencySymbol: _store.currency,
                        inkColor: t.ink,
                        mutedColor: t.muted,
                        onTapCard: () => _openProductDetail(product),
                        onQuickAdd: (key) => _handleQuickAdd(product, key),
                        onRemoveFromBag: () =>
                            _store.removeProductFromBag(product.id),
                      );
                    },
                  ),
                ),
              ),
            ],
            if (s.showFeatured && cfg.products.isNotEmpty) ...[
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
                sliver: SliverToBoxAdapter(
                  child: _SectionHeader(
                    title: s.featuredTitle,
                    inkColor: t.ink,
                    accentColor: t.vermilion,
                    onSeeAll: () => _store.openCategory(cfg.featured.categoryId),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                sliver: SliverToBoxAdapter(
                  child: FeaturedProductBanner(
                    product: cfg.featured,
                    inBag: _store.isInBag(cfg.featured.id),
                    currencySymbol: _store.currency,
                    inkColor: t.ink,
                    onTapCard: () => _openProductDetail(cfg.featured),
                    onQuickAdd: (key) => _handleQuickAdd(cfg.featured, key),
                    onRemoveFromBag: () =>
                        _store.removeProductFromBag(cfg.featured.id),
                  ),
                ),
              ),
            ],
            if (s.showBestSellers) ...[
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                sliver: SliverToBoxAdapter(
                  child: _SectionHeader(
                    title: s.bestSellersTitle,
                    inkColor: t.ink,
                    accentColor: t.vermilion,
                    onSeeAll: () => _store.setTab(1),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 118),
                sliver: _buildProductGridSliver(cfg.bestSellers),
              ),
            ] else
              const SliverToBoxAdapter(child: SizedBox(height: 118)),
          ],
        ],
      ),
    );
  }

  Widget _buildProductGridSliver(List<Product> items) {
    final t = _store.theme;
    return SliverGrid(
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 14,
        mainAxisSpacing: 18,
        childAspectRatio: 0.72,
      ),
      delegate: SliverChildBuilderDelegate(
        (context, index) {
          final product = items[index];
          return ProductCard(
            imageHeight: 176,
            product: product,
            inBag: _store.isInBag(product.id),
            currencySymbol: _store.currency,
            inkColor: t.ink,
            mutedColor: t.muted,
            onTapCard: () => _openProductDetail(product),
            onQuickAdd: (key) => _handleQuickAdd(product, key),
            onRemoveFromBag: () => _store.removeProductFromBag(product.id),
          );
        },
        childCount: items.length,
      ),
    );
  }

  Widget _buildMenuTab() {
    final cfg = _store.config;
    final t = cfg.theme;
    final selectedCatId = _store.selectedCategoryId;

    if (selectedCatId != null) {
      final cat = cfg.categories.firstWhere(
        (c) => c.id == selectedCatId,
        orElse: () => cfg.categories.first,
      );
      final products = cfg.byCategory(cat.id);

      return SafeArea(
        key: ValueKey('menu-cat-$selectedCatId'),
        bottom: false,
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
              sliver: SliverToBoxAdapter(
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: _store.clearCategory,
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: t.subtleSurface,
                        ),
                        child: Icon(
                          Icons.arrow_back_rounded,
                          size: 20,
                          color: t.ink,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            cat.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.6,
                              color: t.ink,
                            ),
                          ),
                          Text(
                            '${cat.count} curated pieces',
                            style: TextStyle(fontSize: 12.5, color: t.muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 118),
              sliver: _buildProductGridSliver(products),
            ),
          ],
        ),
      );
    }

    return SafeArea(
      key: const ValueKey('tab-menu'),
      bottom: false,
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Menu',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1.0,
                      color: t.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Browse by department',
                    style: TextStyle(fontSize: 14, color: t.muted),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 118),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 14,
                mainAxisSpacing: 18,
                childAspectRatio: 0.80,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, i) {
                  final cat = cfg.categories[i];
                  return _CategoryCard(
                    category: cat,
                    inkColor: t.ink,
                    mutedColor: t.muted,
                    onTap: () => _store.openCategory(cat.id),
                  );
                },
                childCount: cfg.categories.length,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSavedTab() {
    final t = _store.theme;
    final savedProducts = _store.config.products
        .where((p) => _store.isSaved(p.id))
        .toList();

    return SafeArea(
      key: const ValueKey('tab-saved'),
      bottom: false,
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Saved',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1.0,
                      color: t.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${savedProducts.length} pieces on your radar',
                    style: TextStyle(fontSize: 14, color: t.muted),
                  ),
                ],
              ),
            ),
          ),
          if (savedProducts.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 80),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.favorite_border_rounded,
                        size: 40,
                        color: t.muted,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Nothing saved yet',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: t.ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Tap any product and hit the heart icon.',
                        style: TextStyle(fontSize: 13.5, color: t.muted),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 118),
              sliver: _buildProductGridSliver(savedProducts),
            ),
        ],
      ),
    );
  }

  Widget _buildProfileTab() {
    final t = _store.theme;
    final b = _store.brand;
    final initial = b.name.isNotEmpty ? b.name[0].toUpperCase() : 'H';

    return SafeArea(
      key: const ValueKey('tab-profile'),
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 118),
        children: [
          Text(
            'Profile',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              letterSpacing: -1.0,
              color: t.ink,
            ),
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: t.deepTeal,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 50,
                      height: 50,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: t.vermilion,
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        initial,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            b.memberName,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            b.memberTier,
                            style: const TextStyle(
                              fontSize: 13,
                              color: Colors.white70,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _ProfileStat(
                      label: 'Orders',
                      value: '${_store.completedOrders}',
                    ),
                    _ProfileStat(
                      label: 'Saved',
                      value: '${_store.savedIds.length}',
                    ),
                    _ProfileStat(
                      label: 'In bag',
                      value: '${_store.totalBagCount}',
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Live Backend Control Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: t.subtleSurface,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _store.isConnected
                            ? const Color(0xFF1DB954)
                            : const Color(0xFFE07A5F),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _store.isConnected
                            ? 'Live Backend · v${_store.config.version}'
                            : 'Offline · Using bundled defaults',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: t.ink,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () async {
                        final ok = await _store.syncNow();
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            behavior: SnackBarBehavior.floating,
                            content: Text(
                              ok
                                  ? 'Synced live v${_store.config.version}'
                                  : 'Backend unreachable at ${_store.serverUrl}',
                            ),
                          ),
                        );
                      },
                      child: const Text('Sync'),
                    ),
                  ],
                ),
                Text(
                  _store.serverUrl,
                  style: TextStyle(fontSize: 12.5, color: t.muted),
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: GestureDetector(
                    onTap: _showServerSettingsDialog,
                    child: Text(
                      'Change server URL',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: t.vermilion,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),
          _ProfileRow(
            icon: Icons.local_shipping_outlined,
            title: 'Orders & tracking',
            subtitle:
                '${_store.completedOrders} orders · Free over ${_store.currency}${b.freeShippingThreshold}',
            inkColor: t.ink,
            mutedColor: t.muted,
            surfaceColor: t.subtleSurface,
            onTap: () => showBagSheet(context: context, store: _store),
          ),
          _ProfileRow(
            icon: Icons.favorite_border_rounded,
            title: 'Saved pieces',
            subtitle: '${_store.savedIds.length} items bookmarked',
            inkColor: t.ink,
            mutedColor: t.muted,
            surfaceColor: t.subtleSurface,
            onTap: () => _store.setTab(2),
          ),
          _ProfileRow(
            icon: Icons.storefront_outlined,
            title: 'Departments',
            subtitle: '${_store.config.categories.length} curated collections',
            inkColor: t.ink,
            mutedColor: t.muted,
            surfaceColor: t.subtleSurface,
            onTap: () => _store.setTab(1),
          ),
          _ProfileRow(
            icon: Icons.credit_card_outlined,
            title: 'Payment methods',
            subtitle: b.paymentSummary,
            inkColor: t.ink,
            mutedColor: t.muted,
            surfaceColor: t.subtleSurface,
          ),
          _ProfileRow(
            icon: Icons.location_on_outlined,
            title: 'Shipping address',
            subtitle: b.shippingAddress,
            inkColor: t.ink,
            mutedColor: t.muted,
            surfaceColor: t.subtleSurface,
          ),
        ],
      ),
    );
  }
}

class _PromoBanner extends StatelessWidget {
  const _PromoBanner({
    required this.promo,
    required this.inkColor,
    required this.onShopNow,
  });

  final PromoBannerConfig promo;
  final Color inkColor;
  final VoidCallback onShopNow;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(
        color: promo.backgroundColor,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  promo.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    color: promo.textColor,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  promo.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: promo.textColor.withValues(alpha: 0.78),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          GestureDetector(
            onTap: onShopNow,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    promo.buttonText,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: inkColor,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Icon(
                    Icons.arrow_forward_rounded,
                    size: 15,
                    color: inkColor,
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

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.inkColor,
    required this.accentColor,
    required this.onSeeAll,
  });

  final String title;
  final Color inkColor;
  final Color accentColor;
  final VoidCallback onSeeAll;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.5,
              color: inkColor,
            ),
          ),
        ),
        const SizedBox(width: 12),
        GestureDetector(
          onTap: onSeeAll,
          child: Text(
            'See all',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: accentColor,
            ),
          ),
        ),
      ],
    );
  }
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({
    required this.category,
    required this.inkColor,
    required this.mutedColor,
    required this.onTap,
  });

  final StoreCategory category;
  final Color inkColor;
  final Color mutedColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: Container(
                width: double.infinity,
                color: category.cardColor,
                child: SmartProductImage(
                  path: category.imagePath,
                  isDarkCard: category.isDarkCard,
                ),
              ),
            ),
          ),
          const SizedBox(height: 9),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  category.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: inkColor,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${category.count}',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: mutedColor,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ProfileStat extends StatelessWidget {
  const _ProfileStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: Colors.white70),
        ),
      ],
    );
  }
}

class _ProfileRow extends StatelessWidget {
  const _ProfileRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.inkColor,
    required this.mutedColor,
    required this.surfaceColor,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color inkColor;
  final Color mutedColor;
  final Color surfaceColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: surfaceColor,
              ),
              child: Icon(icon, size: 20, color: inkColor),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: inkColor,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12.5, color: mutedColor),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: mutedColor),
          ],
        ),
      ),
    );
  }
}
