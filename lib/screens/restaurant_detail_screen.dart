import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_theme.dart';
import '../models/restaurant.dart';
import '../providers/catalog_provider.dart';
import '../widgets/app_network_image.dart';
import '../widgets/app_state_views.dart';
import '../widgets/menu_item_card.dart';
import 'menu_item_detail_screen.dart';

class RestaurantDetailScreen extends ConsumerWidget {
  final Restaurant restaurant;

  const RestaurantDetailScreen({super.key, required this.restaurant});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final menuItemsAsync = ref.watch(restaurantMenuItemsProvider(restaurant.id));
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 230,
            pinned: true,
            foregroundColor: Colors.white,
            backgroundColor: cs.primary,
            flexibleSpace: FlexibleSpaceBar(
              title: Text(
                restaurant.name,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
              background: Stack(
                fit: StackFit.expand,
                children: [
                  AppNetworkImage(
                    url: restaurant.imageUrl,
                    fallbackIcon: Icons.restaurant_outlined,
                    fallbackIconSize: 48,
                    memCacheWidth: 1080,
                  ),
                  // Scrim superior e inferior para legibilidad del botón atrás y título.
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0x55000000),
                          Color(0x00000000),
                          Color(0xB8000000),
                        ],
                        stops: [0.0, 0.45, 1.0],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.md,
                          vertical: AppSpacing.xs,
                        ),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.star_rounded,
                              size: 16,
                              color: Colors.amber.shade700,
                            ),
                            const SizedBox(width: AppSpacing.xs),
                            Text(
                              restaurant.rating.toStringAsFixed(1),
                              style: textTheme.labelLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (restaurant.category != null)
                        Chip(
                          label: Text(restaurant.category!),
                          visualDensity: VisualDensity.compact,
                        ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.md,
                          vertical: AppSpacing.xs,
                        ),
                        decoration: BoxDecoration(
                          color: (restaurant.isOpen ? Colors.green : cs.error)
                              .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.circle,
                              size: 8,
                              color: restaurant.isOpen ? Colors.green : cs.error,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              restaurant.isOpen ? 'Abierto' : 'Cerrado',
                              style: textTheme.labelMedium?.copyWith(
                                color: restaurant.isOpen
                                    ? Colors.green.shade700
                                    : cs.error,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (restaurant.address != null) ...[
                    const SizedBox(height: AppSpacing.md),
                    Row(
                      children: [
                        Icon(
                          Icons.location_on_outlined,
                          size: 18,
                          color: cs.onSurfaceVariant,
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: Text(
                            restaurant.address!,
                            style: textTheme.bodyMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (restaurant.description != null) ...[
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      restaurant.description!,
                      style: textTheme.bodyMedium,
                    ),
                  ],
                  const SizedBox(height: AppSpacing.xl),
                  Text(
                    'Menú',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
          menuItemsAsync.when(
            data: (items) => items.isEmpty
                ? const SliverToBoxAdapter(
                    child: AppEmptyView(
                      icon: Icons.restaurant_menu_outlined,
                      title: 'Este restaurante aún no tiene platillos',
                      subtitle: 'Vuelve más tarde para ver su menú disponible.',
                    ),
                  )
                : SliverPadding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      0,
                      AppSpacing.lg,
                      AppSpacing.xl,
                    ),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final item = items[index];
                          return MenuItemCard(
                            item: item,
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) =>
                                      MenuItemDetailScreen(item: item),
                                ),
                              );
                            },
                          );
                        },
                        childCount: items.length,
                      ),
                    ),
                  ),
            loading: () => const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(AppSpacing.xl),
                child: Center(child: CircularProgressIndicator()),
              ),
            ),
            error: (_, __) => SliverToBoxAdapter(
              child: AppErrorView(
                title: 'No pudimos cargar el menú',
                onRetry: () =>
                    ref.invalidate(restaurantMenuItemsProvider(restaurant.id)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
