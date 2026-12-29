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

/// Formats decimal prices cleanly (`$180` for whole numbers, `$148.50` for cents).
String formatCurrencyAmount(double amount, String symbol) {
  final rounded = amount.roundToDouble();
  if ((amount - rounded).abs() < 0.005) {
    return '$symbol${rounded.toInt()}';
  }
  return '$symbol${amount.toStringAsFixed(2)}';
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
  final double freeShippingThreshold;
  final double shippingFee;
  final String memberName;
  final String memberTier;
  final String shippingAddress;
  final String paymentSummary;
  final String searchHint;

  factory BrandConfig.fromJson(Map<String, dynamic> j) => BrandConfig(
        name: j['name'] as String? ?? 'Hollin',
        currencySymbol: j['currencySymbol'] as String? ?? '\$',
        freeShippingThreshold:
            (j['freeShippingThreshold'] as num?)?.toDouble() ?? 250.0,
        shippingFee: (j['shippingFee'] as num?)?.toDouble() ?? 12.0,
        memberName: j['memberName'] as String? ?? 'Alex Mercer',
        memberTier: j['memberTier'] as String? ?? 'Hollin Studio Member',
        shippingAddress:
            j['shippingAddress'] as String? ?? 'Indiranagar, Bengaluru',
        paymentSummary: j['paymentSummary'] as String? ?? 'Visa ending in 4821',
        searchHint: j['searchHint'] as String? ?? 'Search dresses, watches...',
      );

  static const defaults = BrandConfig(
    name: 'Hollin',
    currencySymbol: '\$',
    freeShippingThreshold: 250.0,
    shippingFee: 12.0,
    memberName: 'Alex Mercer',
    memberTier: 'Hollin Studio Member',
    shippingAddress: 'Indiranagar, Bengaluru',
    paymentSummary: 'Visa ending in 4821',
    searchHint: 'Search dresses, watches...',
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
        desktopBackdrop: parseHexColor(
            j['desktopBackdrop'] as String?, AppColors.desktopBackdrop),
        ink: parseHexColor(j['ink'] as String?, AppColors.ink),
        muted: parseHexColor(j['muted'] as String?, AppColors.muted),
        subtleSurface: parseHexColor(
            j['subtleSurface'] as String?, AppColors.subtleSurface),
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

  factory PromoBannerConfig.fromJson(Map<String, dynamic> j) =>
      PromoBannerConfig(
        visible: j['visible'] as bool? ?? true,
        title: j['title'] as String? ?? 'New season edit',
        subtitle: j['subtitle'] as String? ?? 'Dresses & watches',
        buttonText: j['buttonText'] as String? ?? 'Shop now',
        backgroundColor: parseHexColor(
            j['backgroundColor'] as String?, AppColors.vermilion),
        textColor: parseHexColor(j['textColor'] as String?, Colors.white),
        targetCategoryId: j['targetCategoryId'] as String? ?? 'dresses',
      );

  static const defaults = PromoBannerConfig(
    visible: true,
    title: 'New season edit',
    subtitle: 'Dresses & watches',
    buttonText: 'Shop now',
    backgroundColor: AppColors.vermilion,
    textColor: Colors.white,
    targetCategoryId: 'dresses',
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
        featuredProductId: j['featuredProductId'] as String? ?? '',
        showBestSellers: j['showBestSellers'] as bool? ?? true,
        bestSellersTitle: j['bestSellersTitle'] as String? ?? 'Best sellers',
      );

  static const defaults = SectionsConfig(
    showNewIn: true,
    newInTitle: 'New in',
    showFeatured: true,
    featuredTitle: 'Object of the week',
    featuredProductId: '',
    showBestSellers: true,
    bestSellersTitle: 'Best sellers',
  );
}

class ProductImage {
  const ProductImage({
    required this.id,
    required this.imageUrl,
    required this.altText,
    required this.isPrimary,
    required this.sortOrder,
  });

  final int id;
  final String imageUrl;
  final String altText;
  final bool isPrimary;
  final int sortOrder;

  factory ProductImage.fromJson(Map<String, dynamic> j) => ProductImage(
        id: (j['id'] as num?)?.toInt() ?? 0,
        imageUrl: j['imageUrl'] as String? ?? '',
        altText: j['altText'] as String? ?? '',
        isPrimary: j['isPrimary'] as bool? ?? false,
        sortOrder: (j['sortOrder'] as num?)?.toInt() ?? 0,
      );
}

class ProductVariant {
  const ProductVariant({
    required this.id,
    required this.sku,
    required this.size,
    required this.colour,
    required this.price,
    required this.stockQty,
    this.colourHex,
  });

  final int id;
  final String sku;
  final String size;
  final String colour;
  final String? colourHex;
  final double price;
  final int stockQty;

  bool get inStock => stockQty > 0;

  factory ProductVariant.fromJson(Map<String, dynamic> j) => ProductVariant(
        id: (j['id'] as num?)?.toInt() ?? 0,
        sku: j['sku'] as String? ?? '',
        size: j['size'] as String? ?? '',
        colour: j['colour'] as String? ?? '',
        colourHex: j['colourHex'] as String?,
        price: (j['price'] as num?)?.toDouble() ?? 0,
        stockQty: (j['stockQty'] as num?)?.toInt() ?? 0,
      );
}

class ProductStock {
  const ProductStock({
    required this.productId,
    required this.slug,
    required this.totalStock,
    required this.inStock,
    required this.variants,
  });

  final int productId;
  final String slug;
  final int totalStock;
  final bool inStock;
  final List<ProductVariant> variants;

  factory ProductStock.fromJson(Map<String, dynamic> j) => ProductStock(
        productId: (j['productId'] as num?)?.toInt() ?? 0,
        slug: j['slug'] as String? ?? '',
        totalStock: (j['totalStock'] as num?)?.toInt() ?? 0,
        inStock: j['inStock'] as bool? ?? false,
        variants: (j['variants'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(ProductVariant.fromJson)
            .toList(),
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
    this.dbId = 0,
    this.slug = '',
    this.categoryName = '',
    this.isDarkCard = false,
    this.sizes = const ['One size'],
    this.colours = const [],
    this.images = const [],
    this.variants = const [],
    this.totalStock = 0,
    this.inStock = true,
    this.material = 'Curated studio edition',
    this.inNewIn = false,
    this.inBestSellers = false,
    this.isFeatured = false,
  });

  final int dbId;
  final String id;
  final String slug;
  final String name;
  final double price;
  final String categoryId;
  final String categoryName;
  final String imagePath;
  final List<ProductImage> images;
  final Color cardColor;
  final String description;
  final bool isDarkCard;
  final List<String> sizes;
  final List<String> colours;
  final List<ProductVariant> variants;
  final int totalStock;
  final bool inStock;
  final String material;
  final bool inNewIn;
  final bool inBestSellers;
  final bool isFeatured;

  String priceWith(String currencySymbol) =>
      formatCurrencyAmount(price, currencySymbol);

  String get formattedPrice => formatCurrencyAmount(price, '\$');

  factory Product.fromJson(Map<String, dynamic> j) {
    final rawSizes = j['sizes'];
    final sizes = rawSizes is List
        ? rawSizes.map((e) => e.toString()).where((s) => s.isNotEmpty).toList()
        : const <String>['One size'];

    final rawColours = j['colours'];
    final colours = rawColours is List
        ? rawColours.map((e) => e.toString()).where((s) => s.isNotEmpty).toList()
        : const <String>[];

    final images = (j['images'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(ProductImage.fromJson)
        .where((img) => img.imageUrl.isNotEmpty)
        .toList();

    final variants = (j['variants'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(ProductVariant.fromJson)
        .toList();

    final primaryPath = j['imagePath'] as String? ??
        (images.isNotEmpty ? images.first.imageUrl : 'assets/images/field_watch.jpg');
    final stock = (j['totalStock'] as num?)?.toInt() ?? 0;

    return Product(
      dbId: (j['dbId'] as num?)?.toInt() ?? 0,
      id: j['id'] as String? ?? j['slug'] as String? ?? '',
      slug: j['slug'] as String? ?? j['id'] as String? ?? '',
      name: j['name'] as String? ?? 'Untitled piece',
      price: (j['price'] as num?)?.toDouble() ?? 0.0,
      categoryId: j['categoryId'] as String? ?? '',
      categoryName: j['categoryName'] as String? ?? '',
      imagePath: primaryPath,
      images: images,
      cardColor: parseHexColor(j['cardColor'] as String?, const Color(0xFFECEDEF)),
      description: j['description'] as String? ?? '',
      isDarkCard: j['isDarkCard'] as bool? ?? false,
      sizes: sizes.isEmpty ? const ['One size'] : sizes,
      colours: colours,
      variants: variants,
      totalStock: stock,
      inStock: j['inStock'] as bool? ?? (variants.isEmpty || stock > 0),
      material: j['material'] as String? ?? 'Curated studio edition',
      inNewIn: j['inNewIn'] as bool? ?? false,
      inBestSellers: j['inBestSellers'] as bool? ?? false,
      isFeatured: j['isFeatured'] as bool? ?? false,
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
        id: j['id'] as String? ?? j['slug'] as String? ?? '',
        name: j['name'] as String? ?? 'Collection',
        count: (j['count'] as num?)?.toInt() ?? 0,
        imagePath: j['imagePath'] as String? ?? 'assets/images/field_watch.jpg',
        cardColor: parseHexColor(j['cardColor'] as String?, const Color(0xFFECEDEF)),
        isDarkCard: j['isDarkCard'] as bool? ?? false,
      );
}

class CartEntry {
  CartEntry({
    required this.product,
    required this.size,
    this.cartItemId,
    this.variantId,
    this.colour,
    this.unitPrice,
    this.quantity = 1,
  });

  final Product product;
  final String size;
  final int? cartItemId;
  final int? variantId;
  final String? colour;
  final double? unitPrice;
  int quantity;

  double get effectivePrice => unitPrice ?? product.price;
  double get lineTotal => effectivePrice * quantity;

  factory CartEntry.fromJson(Map<String, dynamic> j) => CartEntry(
        cartItemId: (j['cartItemId'] as num?)?.toInt(),
        variantId: (j['variantId'] as num?)?.toInt(),
        size: j['size'] as String? ?? 'One size',
        colour: j['colour'] as String?,
        unitPrice: (j['unitPrice'] as num?)?.toDouble(),
        quantity: (j['quantity'] as num?)?.toInt() ?? 1,
        product: Product.fromJson(j['product'] as Map<String, dynamic>? ?? {}),
      );
}

class CartSummary {
  const CartSummary({
    required this.items,
    required this.itemCount,
    required this.subtotal,
    required this.shippingFee,
    required this.total,
  });

  final List<CartEntry> items;
  final int itemCount;
  final double subtotal;
  final double shippingFee;
  final double total;

  factory CartSummary.fromJson(Map<String, dynamic> j) => CartSummary(
        items: (j['items'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(CartEntry.fromJson)
            .toList(),
        itemCount: (j['itemCount'] as num?)?.toInt() ?? 0,
        subtotal: (j['subtotal'] as num?)?.toDouble() ?? 0.0,
        shippingFee: (j['shippingFee'] as num?)?.toDouble() ?? 0.0,
        total: (j['total'] as num?)?.toDouble() ?? 0.0,
      );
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
      promoBanner: PromoBannerConfig.fromJson(
          j['promoBanner'] as Map<String, dynamic>? ?? {}),
      sections:
          SectionsConfig.fromJson(j['sections'] as Map<String, dynamic>? ?? {}),
      categories: cats,
      products: prods,
    );
  }

  List<Product> get newIn {
    final marked = products.where((p) => p.inNewIn).toList();
    return marked.isEmpty ? products.take(4).toList() : marked;
  }

  Product? get featured {
    if (products.isEmpty) return null;
    for (final p in products) {
      if (p.id == sections.featuredProductId) return p;
    }
    for (final p in products) {
      if (p.isFeatured) return p;
    }
    return products.first;
  }

  List<Product> get bestSellers {
    final marked = products.where((p) => p.inBestSellers).toList();
    return marked.isEmpty ? products : marked;
  }

  List<Product> byCategory(String categoryId) =>
      products.where((p) => p.categoryId == categoryId).toList();

  /// Empty catalog by default — populated live from MySQL via the Shelf backend API.
  static const StorefrontConfig defaults = StorefrontConfig(
    version: 0,
    brand: BrandConfig.defaults,
    theme: ThemeConfig.defaults,
    promoBanner: PromoBannerConfig.defaults,
    sections: SectionsConfig.defaults,
    categories: <StoreCategory>[],
    products: <Product>[],
  );
}
