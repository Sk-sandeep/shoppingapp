import 'package:material_ui/material_ui.dart';

/// Parses `#RRGGBB` or `#AARRGGBB` hex strings returned by the backend server.
Color parseHexColor(String? raw, Color fallback) {
  if (raw == null || raw.isEmpty) return fallback;
  var hex = raw.trim().replaceFirst('#', '');
  if (hex.length == 6) hex = 'FF$hex';
  if (hex.length != 8) return fallback;
  final value = int.tryParse(hex, radix: 16);
  if (value == null) return fallback;
  return Color(value);
}

/// Default brand accent tokens (overridable live from the backend server).
class AppColors {
  static const Color canvas = Color(0xFFFFFFFF);
  static const Color desktopBackdrop = Color(0xFFECECE9);
  static const Color ink = Color(0xFF111111);
  static const Color muted = Color(0xFF7A7A7A);
  static const Color subtleSurface = Color(0xFFF4F4F2);
  static const Color hairline = Color(0xFFE7E7E4);
  static const Color vermilion = Color(0xFFF2380F);
  static const Color deepTeal = Color(0xFF0B4B57);
  static const Color sage = Color(0xFFCFD8C0);
  static const Color blush = Color(0xFFF7CFD6);
  static const Color mistGrey = Color(0xFFECEDEF);
  static const Color royalBlue = Color(0xFF2B62D9);
  static const Color butterYellow = Color(0xFFFBE97A);
  static const Color peach = Color(0xFFF4CEBE);
}

class BrandConfig {
  const BrandConfig({
    required this.name,
    required this.currencySymbol,
    required this.freeShippingThreshold,
    required this.shippingFee,
    required this.memberName,
    required this.memberTier,
    required this.shippingAddress,
    required this.paymentSummary,
    required this.searchHint,
  });

  final String name;
  final String currencySymbol;
  final int freeShippingThreshold;
  final int shippingFee;
  final String memberName;
  final String memberTier;
  final String shippingAddress;
  final String paymentSummary;
  final String searchHint;

  factory BrandConfig.fromJson(Map<String, dynamic> j) => BrandConfig(
        name: j['name'] as String? ?? 'Hollin',
        currencySymbol: j['currencySymbol'] as String? ?? '\$',
        freeShippingThreshold: (j['freeShippingThreshold'] as num?)?.toInt() ?? 250,
        shippingFee: (j['shippingFee'] as num?)?.toInt() ?? 12,
        memberName: j['memberName'] as String? ?? 'Alex Mercer',
        memberTier: j['memberTier'] as String? ?? 'Hollin Studio Member',
        shippingAddress: j['shippingAddress'] as String? ?? 'Indiranagar, Bengaluru',
        paymentSummary: j['paymentSummary'] as String? ?? 'Visa ending in 4821',
        searchHint: j['searchHint'] as String? ?? 'Search jackets, lamps, watches...',
      );

  static const defaults = BrandConfig(
    name: 'Hollin',
    currencySymbol: '\$',
    freeShippingThreshold: 250,
    shippingFee: 12,
    memberName: 'Alex Mercer',
    memberTier: 'Hollin Studio Member',
    shippingAddress: 'Indiranagar, Bengaluru',
    paymentSummary: 'Visa ending in 4821',
    searchHint: 'Search jackets, lamps, watches...',
  );
}

class ThemeConfig {
  const ThemeConfig({
    required this.canvas,
    required this.desktopBackdrop,
    required this.ink,
    required this.muted,
    required this.subtleSurface,
    required this.vermilion,
    required this.deepTeal,
    required this.showDesktopFrame,
  });

  final Color canvas;
  final Color desktopBackdrop;
  final Color ink;
  final Color muted;
  final Color subtleSurface;
  final Color vermilion;
  final Color deepTeal;
  final bool showDesktopFrame;

  factory ThemeConfig.fromJson(Map<String, dynamic> j) => ThemeConfig(
        canvas: parseHexColor(j['canvas'] as String?, AppColors.canvas),
        desktopBackdrop:
            parseHexColor(j['desktopBackdrop'] as String?, AppColors.desktopBackdrop),
        ink: parseHexColor(j['ink'] as String?, AppColors.ink),
        muted: parseHexColor(j['muted'] as String?, AppColors.muted),
        subtleSurface:
            parseHexColor(j['subtleSurface'] as String?, AppColors.subtleSurface),
        vermilion: parseHexColor(j['vermilion'] as String?, AppColors.vermilion),
        deepTeal: parseHexColor(j['deepTeal'] as String?, AppColors.deepTeal),
        showDesktopFrame: j['showDesktopFrame'] as bool? ?? true,
      );

  static const defaults = ThemeConfig(
    canvas: AppColors.canvas,
    desktopBackdrop: AppColors.desktopBackdrop,
    ink: AppColors.ink,
    muted: AppColors.muted,
    subtleSurface: AppColors.subtleSurface,
    vermilion: AppColors.vermilion,
    deepTeal: AppColors.deepTeal,
    showDesktopFrame: true,
  );
}

class PromoBannerConfig {
  const PromoBannerConfig({
    required this.visible,
    required this.title,
    required this.subtitle,
    required this.buttonText,
    required this.backgroundColor,
    required this.textColor,
    required this.targetCategoryId,
  });

  final bool visible;
  final String title;
  final String subtitle;
  final String buttonText;
  final Color backgroundColor;
  final Color textColor;
  final String targetCategoryId;

  factory PromoBannerConfig.fromJson(Map<String, dynamic> j) => PromoBannerConfig(
        visible: j['visible'] as bool? ?? true,
        title: j['title'] as String? ?? 'Puffer jackets',
        subtitle: j['subtitle'] as String? ?? 'Until 8 January',
        buttonText: j['buttonText'] as String? ?? 'Shop now',
        backgroundColor:
            parseHexColor(j['backgroundColor'] as String?, AppColors.vermilion),
        textColor: parseHexColor(j['textColor'] as String?, Colors.white),
        targetCategoryId: j['targetCategoryId'] as String? ?? 'outerwear',
      );

  static const defaults = PromoBannerConfig(
    visible: true,
    title: 'Puffer jackets',
    subtitle: 'Until 8 January',
    buttonText: 'Shop now',
    backgroundColor: AppColors.vermilion,
    textColor: Colors.white,
    targetCategoryId: 'outerwear',
  );
}

class SectionsConfig {
  const SectionsConfig({
    required this.showNewIn,
    required this.newInTitle,
    required this.showFeatured,
    required this.featuredTitle,
    required this.featuredProductId,
    required this.showBestSellers,
    required this.bestSellersTitle,
  });

  final bool showNewIn;
  final String newInTitle;
  final bool showFeatured;
  final String featuredTitle;
  final String featuredProductId;
  final bool showBestSellers;
  final String bestSellersTitle;

  factory SectionsConfig.fromJson(Map<String, dynamic> j) => SectionsConfig(
        showNewIn: j['showNewIn'] as bool? ?? true,
        newInTitle: j['newInTitle'] as String? ?? 'New in',
        showFeatured: j['showFeatured'] as bool? ?? true,
        featuredTitle: j['featuredTitle'] as String? ?? 'Object of the week',
        featuredProductId: j['featuredProductId'] as String? ?? 'mushroom-lamp',
        showBestSellers: j['showBestSellers'] as bool? ?? true,
        bestSellersTitle: j['bestSellersTitle'] as String? ?? 'Best sellers',
      );

  static const defaults = SectionsConfig(
    showNewIn: true,
    newInTitle: 'New in',
    showFeatured: true,
    featuredTitle: 'Object of the week',
    featuredProductId: 'mushroom-lamp',
    showBestSellers: true,
    bestSellersTitle: 'Best sellers',
  );
}

class Product {
  const Product({
    required this.id,
    required this.name,
    required this.price,
    required this.categoryId,
    required this.imagePath,
    required this.cardColor,
    required this.description,
    this.isDarkCard = false,
    this.sizes = const ['S', 'M', 'L', 'XL'],
    this.material = 'Curated studio edition',
    this.inNewIn = false,
    this.inBestSellers = false,
  });

  final String id;
  final String name;
  final int price;
  final String categoryId;
  final String imagePath;
  final Color cardColor;
  final String description;
  final bool isDarkCard;
  final List<String> sizes;
  final String material;
  final bool inNewIn;
  final bool inBestSellers;

  String priceWith(String currencySymbol) => '$currencySymbol$price';
  String get formattedPrice => '\$$price';

  factory Product.fromJson(Map<String, dynamic> j) {
    final rawSizes = j['sizes'];
    final sizes = rawSizes is List
        ? rawSizes.map((e) => e.toString()).where((s) => s.isNotEmpty).toList()
        : const <String>['One size'];

    return Product(
      id: j['id'] as String? ?? '',
      name: j['name'] as String? ?? 'Untitled piece',
      price: (j['price'] as num?)?.toInt() ?? 0,
      categoryId: j['categoryId'] as String? ?? 'outerwear',
      imagePath: j['imagePath'] as String? ?? 'assets/images/trail_runner.jpg',
      cardColor: parseHexColor(j['cardColor'] as String?, AppColors.mistGrey),
      description: j['description'] as String? ?? '',
      isDarkCard: j['isDarkCard'] as bool? ?? false,
      sizes: sizes.isEmpty ? const ['One size'] : sizes,
      material: j['material'] as String? ?? 'Curated studio edition',
      inNewIn: j['inNewIn'] as bool? ?? false,
      inBestSellers: j['inBestSellers'] as bool? ?? false,
    );
  }
}

class StoreCategory {
  const StoreCategory({
    required this.id,
    required this.name,
    required this.count,
    required this.imagePath,
    required this.cardColor,
    this.isDarkCard = false,
  });

  final String id;
  final String name;
  final int count;
  final String imagePath;
  final Color cardColor;
  final bool isDarkCard;

  factory StoreCategory.fromJson(Map<String, dynamic> j) => StoreCategory(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? 'Collection',
        count: (j['count'] as num?)?.toInt() ?? 0,
        imagePath: j['imagePath'] as String? ?? 'assets/images/eyewear.jpg',
        cardColor: parseHexColor(j['cardColor'] as String?, AppColors.mistGrey),
        isDarkCard: j['isDarkCard'] as bool? ?? false,
      );
}

class CartEntry {
  CartEntry({
    required this.product,
    required this.size,
    this.quantity = 1,
  });

  final Product product;
  final String size;
  int quantity;

  int get lineTotal => product.price * quantity;
}

class StorefrontConfig {
  const StorefrontConfig({
    required this.version,
    required this.brand,
    required this.theme,
    required this.promoBanner,
    required this.sections,
    required this.categories,
    required this.products,
  });

  final int version;
  final BrandConfig brand;
  final ThemeConfig theme;
  final PromoBannerConfig promoBanner;
  final SectionsConfig sections;
  final List<StoreCategory> categories;
  final List<Product> products;

  factory StorefrontConfig.fromJson(Map<String, dynamic> j) {
    final cats = (j['categories'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(StoreCategory.fromJson)
        .toList();
    final prods = (j['products'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(Product.fromJson)
        .toList();

    return StorefrontConfig(
      version: (j['version'] as num?)?.toInt() ?? 1,
      brand: BrandConfig.fromJson(j['brand'] as Map<String, dynamic>? ?? {}),
      theme: ThemeConfig.fromJson(j['theme'] as Map<String, dynamic>? ?? {}),
      promoBanner:
          PromoBannerConfig.fromJson(j['promoBanner'] as Map<String, dynamic>? ?? {}),
      sections: SectionsConfig.fromJson(j['sections'] as Map<String, dynamic>? ?? {}),
      categories: cats.isEmpty ? CatalogData.categories : cats,
      products: prods.isEmpty ? CatalogData.products : prods,
    );
  }

  List<Product> get newIn {
    final marked = products.where((p) => p.inNewIn).toList();
    return marked.isEmpty ? products.take(4).toList() : marked;
  }

  Product get featured {
    return products.firstWhere(
      (p) => p.id == sections.featuredProductId,
      orElse: () => products.first,
    );
  }

  List<Product> get bestSellers {
    final marked = products.where((p) => p.inBestSellers).toList();
    return marked.isEmpty ? products : marked;
  }

  List<Product> byCategory(String categoryId) =>
      products.where((p) => p.categoryId == categoryId).toList();

  static const StorefrontConfig defaults = StorefrontConfig(
    version: 0,
    brand: BrandConfig.defaults,
    theme: ThemeConfig.defaults,
    promoBanner: PromoBannerConfig.defaults,
    sections: SectionsConfig.defaults,
    categories: CatalogData.categories,
    products: CatalogData.products,
  );
}

class CatalogData {
  static const List<Product> products = [
    Product(
      id: 'trail-runner',
      name: 'Trail runner',
      price: 128,
      categoryId: 'footwear',
      imagePath: 'assets/images/trail_runner.jpg',
      cardColor: AppColors.sage,
      description:
          'Lightweight trail silhouette pairing breathable mesh with forest suede overlays and a high-grip gum outsole.',
      sizes: ['40', '41', '42', '43', '44'],
      material: 'Recycled mesh · Suede · Gum rubber',
      inNewIn: true,
      inBestSellers: true,
    ),
    Product(
      id: 'roll-top-pack',
      name: 'Roll-top pack',
      price: 165,
      categoryId: 'bags',
      imagePath: 'assets/images/rolltop_pack.jpg',
      cardColor: AppColors.blush,
      description:
          'Weather-resistant waxed canvas backpack with vegetable-tanned leather straps, solid brass hardware, and a padded 16" sleeve.',
      sizes: ['22L', '28L'],
      material: 'Waxed cotton · Full-grain leather',
      inNewIn: true,
      inBestSellers: true,
    ),
    Product(
      id: 'mushroom-lamp',
      name: 'Mushroom lamp',
      price: 140,
      categoryId: 'lighting',
      imagePath: 'assets/images/mushroom_lamp.jpg',
      cardColor: AppColors.deepTeal,
      isDarkCard: true,
      description:
          'Sculptural glossy tangerine dome lamp casting a warm ambient halo. Touch-dimmable LED core with braided fabric cord.',
      sizes: ['One size'],
      material: 'Gloss acrylic · Brushed alloy',
    ),
    Product(
      id: 'field-watch',
      name: 'Field watch',
      price: 180,
      categoryId: 'watches',
      imagePath: 'assets/images/field_watch.jpg',
      cardColor: AppColors.mistGrey,
      description:
          'Minimalist 38mm stainless steel field watch with crisp matte dial, sapphire crystal, and supple vermilion leather strap.',
      sizes: ['38mm', '40mm'],
      material: '316L steel · Sapphire · Leather',
      inBestSellers: true,
    ),
    Product(
      id: 'puffer-jacket',
      name: 'Puffer jacket',
      price: 210,
      categoryId: 'outerwear',
      imagePath: 'assets/images/puffer_jacket.jpg',
      cardColor: AppColors.vermilion,
      isDarkCard: true,
      description:
          'High-loft insulated down jacket in crinkled cobalt ripstop with matte storm zip and warm fleece-lined hand pockets.',
      sizes: ['XS', 'S', 'M', 'L', 'XL'],
      material: 'Ripstop nylon · 700-fill down',
      inBestSellers: true,
    ),
    Product(
      id: 'cable-knit',
      name: 'Cable-knit sweater',
      price: 135,
      categoryId: 'knitwear',
      imagePath: 'assets/images/knit_sweater.jpg',
      cardColor: AppColors.royalBlue,
      isDarkCard: true,
      description:
          'Chunky heritage cable-knit crew woven in warm ochre merino wool. Relaxed boxy shoulder with ribbed cuffs and hem.',
      sizes: ['XS', 'S', 'M', 'L', 'XL'],
      material: '100% extra-fine merino wool',
      inBestSellers: true,
    ),
    Product(
      id: 'tortoise-shades',
      name: 'Tortoise eyewear',
      price: 95,
      categoryId: 'eyewear',
      imagePath: 'assets/images/eyewear.jpg',
      cardColor: AppColors.butterYellow,
      description:
          'Hand-polished bio-acetate frames with rich amber tortoiseshell patterning and UV400 polarized gradient lenses.',
      sizes: ['Standard', 'Wide'],
      material: 'Bio-acetate · UV400 lenses',
      inNewIn: true,
      inBestSellers: true,
    ),
    Product(
      id: 'stoneware-vase',
      name: 'Stoneware vase',
      price: 68,
      categoryId: 'ceramics',
      imagePath: 'assets/images/ceramic_vase.jpg',
      cardColor: AppColors.peach,
      description:
          'Wheel-thrown matte ivory vessel with sculptural twin handles. Sealed interior ready for fresh stems or dried botanicals.',
      sizes: ['Small', 'Tall'],
      material: 'Glazed matte stoneware',
      inNewIn: true,
    ),
  ];

  static const List<StoreCategory> categories = [
    StoreCategory(
      id: 'watches',
      name: 'Watches',
      count: 19,
      imagePath: 'assets/images/field_watch.jpg',
      cardColor: AppColors.mistGrey,
    ),
    StoreCategory(
      id: 'lighting',
      name: 'Lighting',
      count: 12,
      imagePath: 'assets/images/mushroom_lamp.jpg',
      cardColor: AppColors.deepTeal,
      isDarkCard: true,
    ),
    StoreCategory(
      id: 'knitwear',
      name: 'Knitwear',
      count: 36,
      imagePath: 'assets/images/knit_sweater.jpg',
      cardColor: AppColors.royalBlue,
      isDarkCard: true,
    ),
    StoreCategory(
      id: 'eyewear',
      name: 'Eyewear',
      count: 24,
      imagePath: 'assets/images/eyewear.jpg',
      cardColor: AppColors.butterYellow,
    ),
    StoreCategory(
      id: 'outerwear',
      name: 'Outerwear',
      count: 28,
      imagePath: 'assets/images/puffer_jacket.jpg',
      cardColor: AppColors.vermilion,
      isDarkCard: true,
    ),
    StoreCategory(
      id: 'footwear',
      name: 'Footwear',
      count: 42,
      imagePath: 'assets/images/trail_runner.jpg',
      cardColor: AppColors.sage,
    ),
    StoreCategory(
      id: 'bags',
      name: 'Bags',
      count: 17,
      imagePath: 'assets/images/rolltop_pack.jpg',
      cardColor: AppColors.blush,
    ),
    StoreCategory(
      id: 'ceramics',
      name: 'Ceramics',
      count: 14,
      imagePath: 'assets/images/ceramic_vase.jpg',
      cardColor: AppColors.peach,
    ),
  ];
}
