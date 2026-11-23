import 'package:flutter/material.dart';

/// Imagen de red con placeholder neutro, aparición suave (fade-in)
/// y respaldo discreto si falla la carga.
class AppNetworkImage extends StatelessWidget {
  final String? url;
  final BoxFit fit;
  final IconData fallbackIcon;
  final double fallbackIconSize;
  final Color? placeholderColor;
  final Color? fallbackIconColor;

  const AppNetworkImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.fallbackIcon = Icons.fastfood_outlined,
    this.fallbackIconSize = 28,
    this.placeholderColor,
    this.fallbackIconColor,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = placeholderColor ?? cs.surfaceContainerHighest;
    final iconColor = fallbackIconColor ?? cs.onSurfaceVariant.withValues(alpha: 0.7);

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

    return Image.network(
      src,
      fit: fit,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded) return child;
        return Stack(
          fit: StackFit.expand,
          children: [
            placeholder(),
            AnimatedOpacity(
              opacity: frame == null ? 0 : 1,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              child: child,
            ),
          ],
        );
      },
      errorBuilder: (_, __, ___) => placeholder(showIcon: true),
    );
  }
}
