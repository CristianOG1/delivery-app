import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// Imagen de red con caché en disco/memoria, decodificación acotada (`memCacheWidth`),
/// aparición suave y respaldo discreto si falla la carga.
class AppNetworkImage extends StatelessWidget {
  final String? url;
  final BoxFit fit;
  final IconData fallbackIcon;
  final double fallbackIconSize;
  final Color? placeholderColor;
  final Color? fallbackIconColor;
  final int? memCacheWidth;
  final int? maxWidthDiskCache;

  const AppNetworkImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.fallbackIcon = Icons.fastfood_outlined,
    this.fallbackIconSize = 28,
    this.placeholderColor,
    this.fallbackIconColor,
    this.memCacheWidth = 600,
    this.maxWidthDiskCache,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = placeholderColor ?? cs.surfaceContainerHighest;
    final iconColor =
        fallbackIconColor ?? cs.onSurfaceVariant.withValues(alpha: 0.7);

    Widget placeholder({bool showIcon = false}) => ColoredBox(
          color: bg,
          child: showIcon
              ? Center(
                  child: Icon(
                    fallbackIcon,
                    size: fallbackIconSize,
                    color: iconColor,
                  ),
                )
              : null,
        );

    final src = url?.trim();
    if (src == null || src.isEmpty) {
      return placeholder(showIcon: true);
    }

    final diskWidth = maxWidthDiskCache ?? memCacheWidth;

    return CachedNetworkImage(
      imageUrl: src,
      fit: fit,
      memCacheWidth: memCacheWidth,
      maxWidthDiskCache: diskWidth,
      fadeInDuration: const Duration(milliseconds: 150),
      fadeOutDuration: const Duration(milliseconds: 100),
      placeholder: (_, __) => placeholder(),
      errorWidget: (_, __, ___) => placeholder(showIcon: true),
    );
  }
}
