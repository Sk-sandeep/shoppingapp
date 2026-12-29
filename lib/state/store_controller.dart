import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models/catalog.dart';
import '../services/backend_service.dart';

class StoreController extends ChangeNotifier {
  StoreController({
    BackendService? backend,
    this.enableLiveSync = true,
  }) : _backend = backend ?? BackendService() {
    // Seed with 1 item so the bag badge feels alive on launch.
    if (_config.products.isNotEmpty) {
      _cart.add(CartEntry(
        product: _config.products.first,
        size: _config.products.first.sizes.first,
      ));
    }
    _savedIds.addAll(['mushroom-lamp', 'field-watch']);

    if (enableLiveSync) {
      syncNow();
      _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    }
  }

  final BackendService _backend;
  final bool enableLiveSync;
  Timer? _pollTimer;
  bool _disposed = false;
  bool _syncing = false;

  StorefrontConfig _config = StorefrontConfig.defaults;
  bool _isConnected = false;
  DateTime? _lastSyncedAt;

  int _tabIndex = 0;
  String? _selectedCategoryId;
  String _searchQuery = '';
  final List<CartEntry> _cart = [];
  final Set<String> _savedIds = {};
  int _completedOrders = 2;

  StorefrontConfig get config => _config;
  bool get isConnected => _isConnected;
  DateTime? get lastSyncedAt => _lastSyncedAt;
  String get serverUrl => _backend.baseUrl;

  BrandConfig get brand => _config.brand;
  ThemeConfig get theme => _config.theme;
  PromoBannerConfig get promoBanner => _config.promoBanner;
  SectionsConfig get sections => _config.sections;
  String get currency => _config.brand.currencySymbol;

  int get tabIndex => _tabIndex;
  String? get selectedCategoryId => _selectedCategoryId;
  String get searchQuery => _searchQuery;
  List<CartEntry> get cart => List.unmodifiable(_cart);
  Set<String> get savedIds => Set.unmodifiable(_savedIds);
  int get completedOrders => _completedOrders;

  int get totalBagCount => _cart.fold(0, (sum, e) => sum + e.quantity);
  int get subtotal => _cart.fold(0, (sum, e) => sum + e.lineTotal);
  int get shipping => subtotal == 0 || subtotal >= brand.freeShippingThreshold
      ? 0
      : brand.shippingFee;
  int get total => subtotal + shipping;

  bool isInBag(String productId) =>
      _cart.any((entry) => entry.product.id == productId);

  bool isSaved(String productId) => _savedIds.contains(productId);

  Future<void> _poll() async {
    if (_syncing || _disposed) return;
    _syncing = true;
    try {
      final remoteVersion = await _backend.fetchVersion();
      if (_disposed) return;
      if (remoteVersion == null) {
        if (_isConnected) {
          _isConnected = false;
          notifyListeners();
        }
        return;
      }

      if (!_isConnected || remoteVersion != _config.version) {
        final nextConfig = await _backend.fetchConfig();
        if (_disposed) return;
        if (nextConfig != null) {
          _applyConfig(nextConfig);
        }
      }
    } finally {
      _syncing = false;
    }
  }

  Future<bool> syncNow() async {
    if (_disposed) return false;
    final nextConfig = await _backend.fetchConfig();
    if (_disposed) return false;
    if (nextConfig != null) {
      _applyConfig(nextConfig);
      return true;
    }
    _isConnected = false;
    notifyListeners();
    return false;
  }

  void _applyConfig(StorefrontConfig next) {
    _config = next;
    _isConnected = true;
    _lastSyncedAt = DateTime.now();

    // Refresh product snapshots already sitting in the bag so price/name edits reflect live.
    for (var i = 0; i < _cart.length; i++) {
      final existing = _cart[i];
      final updated = next.products.where((p) => p.id == existing.product.id);
      if (updated.isNotEmpty) {
        _cart[i] = CartEntry(
          product: updated.first,
          size: existing.size,
          quantity: existing.quantity,
        );
      }
    }
    notifyListeners();
  }

  Future<bool> updateServerUrl(String url) async {
    _backend.setBaseUrl(url);
    return syncNow();
  }

  void setTab(int index) {
    if (_tabIndex == index && _selectedCategoryId == null) return;
    _tabIndex = index;
    if (index != 1) {
      _selectedCategoryId = null;
    }
    notifyListeners();
  }

  void openCategory(String categoryId) {
    _tabIndex = 1;
    _selectedCategoryId = categoryId;
    notifyListeners();
  }

  void clearCategory() {
    _selectedCategoryId = null;
    notifyListeners();
  }

  void setSearchQuery(String query) {
    _searchQuery = query;
    notifyListeners();
  }

  void addToBag(Product product, {String? size}) {
    final chosenSize = size ?? product.sizes.first;
    final idx = _cart.indexWhere(
      (e) => e.product.id == product.id && e.size == chosenSize,
    );
    if (idx >= 0) {
      _cart[idx].quantity++;
    } else {
      _cart.add(CartEntry(product: product, size: chosenSize));
    }
    notifyListeners();
  }

  void removeProductFromBag(String productId) {
    _cart.removeWhere((e) => e.product.id == productId);
    notifyListeners();
  }

  void updateQuantity(CartEntry entry, int delta) {
    final idx = _cart.indexOf(entry);
    if (idx < 0) return;
    final next = _cart[idx].quantity + delta;
    if (next <= 0) {
      _cart.removeAt(idx);
    } else {
      _cart[idx].quantity = next;
    }
    notifyListeners();
  }

  void toggleSaved(String productId) {
    if (_savedIds.contains(productId)) {
      _savedIds.remove(productId);
    } else {
      _savedIds.add(productId);
    }
    notifyListeners();
  }

  void placeOrder() {
    if (_cart.isEmpty) return;
    final snapshot = List<CartEntry>.of(_cart);
    final orderTotal = total;
    _completedOrders++;
    _cart.clear();
    notifyListeners();

    if (enableLiveSync) {
      _backend.submitOrder(items: snapshot, total: orderTotal);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _pollTimer?.cancel();
    super.dispose();
  }
}
