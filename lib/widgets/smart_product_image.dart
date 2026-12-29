import 'package:material_ui/material_ui.dart';

/// Renders either a bundled local asset (`assets/images/...`) OR any remote
/// image URL (`https://...` / `http://...`) pushed from the backend server.
class SmartProductImage extends StatelessWidget {
  const SmartProductImage({
    super.key,
    required this.path,
    this.isDarkCard = false,
    this.fit = BoxFit.cover,
  });

  final String path;
  final bool isDarkCard;
  final BoxFit fit;

  bool get _isNetwork =>
      path.startsWith('http://') || path.startsWith('https://');

  @override
  Widget build(BuildContext context) {
    Widget fallback() => Center(
          child: Icon(
            Icons.inventory_2_outlined,
            size: 38,
            color: isDarkCard ? Colors.white60 : Colors.black26,
          ),
        );

    if (_isNetwork) {
      return Image.network(
        path,
        fit: fit,
        errorBuilder: (_, _, _) => fallback(),
      );
    }

    return Image.asset(
      path,
      fit: fit,
      errorBuilder: (_, _, _) => fallback(),
    );
  }
}
