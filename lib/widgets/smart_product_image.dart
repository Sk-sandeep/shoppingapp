import 'package:material_ui/material_ui.dart';

import '../services/backend_service.dart';

/// Renders either a bundled local asset (`assets/images/...`), a relative
/// backend path (`/assets/...`), OR any remote image URL (`https://...` /
/// `http://...`) pushed from the backend server.
class SmartProductImage extends StatelessWidget {
  const SmartProductImage({
    super.key,
    required this.path,
    this.isDarkCard = false,
    this.fit = BoxFit.cover,
    this.cacheWidth,
    this.cacheHeight,
    this.baseUrl,
  });

  final String path;
  final bool isDarkCard;
  final BoxFit fit;
  final int? cacheWidth;
  final int? cacheHeight;
  final String? baseUrl;

  bool get _isAbsoluteNetwork =>
      path.startsWith('http://') || path.startsWith('https://');

  bool get _isRelativeNetwork => path.startsWith('/');

  String get _resolvedNetworkUrl {
    if (_isAbsoluteNetwork) return path;
    final base = (baseUrl ?? BackendService.activeBaseUrl).trim();
    final normalizedBase =
        base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    return '$normalizedBase$path';
  }

  @override
  Widget build(BuildContext context) {
    Widget fallback() => Center(
          child: Icon(
            Icons.inventory_2_outlined,
            size: 38,
            color: isDarkCard ? Colors.white60 : Colors.black26,
          ),
        );

    if (_isAbsoluteNetwork || _isRelativeNetwork) {
      return Image.network(
        _resolvedNetworkUrl,
        fit: fit,
        cacheWidth: cacheWidth,
        cacheHeight: cacheHeight,
        loadingBuilder: (context, child, loadingProgress) {
          if (loadingProgress == null) return child;
          final total = loadingProgress.expectedTotalBytes;
          final progress = total != null && total > 0
              ? loadingProgress.cumulativeBytesLoaded / total
              : null;
          return Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                value: progress,
                color: isDarkCard ? Colors.white54 : Colors.black26,
              ),
            ),
          );
        },
        errorBuilder: (_, _, _) => fallback(),
      );
    }

    return Image.asset(
      path,
      fit: fit,
      cacheWidth: cacheWidth,
      cacheHeight: cacheHeight,
      errorBuilder: (_, _, _) => fallback(),
    );
  }
}
