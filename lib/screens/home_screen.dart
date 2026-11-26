import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_theme.dart';
import '../providers/auth_provider.dart';
import '../providers/cart_provider.dart';
import '../providers/catalog_provider.dart';
import '../widgets/app_state_views.dart';
import '../widgets/menu_item_card.dart';
import '../widgets/offer_card.dart';
import '../widgets/restaurant_card.dart';
import 'cart_screen.dart';
import 'menu_item_detail_screen.dart';
import 'my_orders_screen.dart';
import 'profile_screen.dart';
import 'restaurant_detail_screen.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _tabIndex = 0;
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(
      text: ref.read(searchQueryProvider),
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _limpiarBusqueda() {
    _searchController.clear();
    ref.read(searchQueryProvider.notifier).state = '';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // IndexedStack mantiene vivas las 3 pestañas y preserva el scroll.
      body: IndexedStack(
        index: _tabIndex,
        children: [
          _CatalogoTab(
            searchController: _searchController,
            onClearSearch: _limpiarBusqueda,
          ),
          const MyOrdersScreen(),
          const ProfileScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (index) => setState(() => _tabIndex = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Inicio',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: 'Pedidos',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outlined),
            selectedIcon: Icon(Icons.person),
            label: 'Perfil',
          ),
        ],
      ),
    );
  }
}

/// Botón del carrito aislado para que solo se reconstruya al cambiar el conteo.
class _CartBadgeButton extends ConsumerWidget {
  const _CartBadgeButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cartCount = ref.watch(
      cartProvider.select(
        (items) => items.fold<int>(0, (sum, item) => sum + item.quantity),
      ),
    );

    return IconButton(
      tooltip: 'Mi carrito',
      icon: Badge.count(
        count: cartCount,
        isLabelVisible: cartCount > 0,
        child: const Icon(Icons.shopping_cart_outlined),
      ),
      onPressed: () {
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const CartScreen()),
        );
      },
    );
  }
}

class _CatalogoTab extends ConsumerWidget {
  final TextEditingController searchController;
  final VoidCallback onClearSearch;

  const _CatalogoTab({
    required this.searchController,
    required this.onClearSearch,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final firstName = ref.watch(
      currentUserProvider.select(
        (u) => (u?.fullName ?? u?.email ?? '').split(' ').first,
      ),
    );
    final hasQuery = ref.watch(
      searchQueryProvider.select((q) => q.isNotEmpty),
    );
    final featuredAsync = ref.watch(featuredItemsProvider);
    final restaurantsAsync = ref.watch(filteredRestaurantsProvider);
    final menuItemsAsync = ref.watch(filteredMenuItemsProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(firstName.isEmpty ? 'Delivery App' : 'Hola, $firstName'),
        actions: const [
          _CartBadgeButton(),
          SizedBox(width: AppSpacing.xs),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(restaurantsProvider);
          ref.invalidate(featuredItemsProvider);
          ref.invalidate(allMenuItemsProvider);
        },
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.sm,
                AppSpacing.lg,
                0,
              ),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ---------- Buscador ----------
                    TextField(
                      controller: searchController,
                      textInputAction: TextInputAction.search,
                      onChanged: (value) =>
                          ref.read(searchQueryProvider.notifier).state = value,
                      decoration: InputDecoration(
                        hintText: 'Busca restaurantes o platillos...',
                        prefixIcon: const Icon(Icons.search_outlined),
                        suffixIcon: hasQuery
                            ? IconButton(
                                tooltip: 'Limpiar búsqueda',
                                icon: const Icon(Icons.close_outlined),
                                onPressed: onClearSearch,
                              )
                            : null,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xl),

                    // ---------- Ofertas ----------
                    const _SectionTitle('Ofertas para ti'),
                    const SizedBox(height: AppSpacing.md),
                    SizedBox(
                      height: 122,
                      child: featuredAsync.when(
                        data: (items) => items.isEmpty
                            ? const AppEmptyView(
                                icon: Icons.local_offer_outlined,
                                title: 'Sin ofertas por ahora',
                                compact: true,
                              )
                            : ListView.builder(
                                scrollDirection: Axis.horizontal,
                                itemCount: items.length,
                                itemBuilder: (_, index) {
                                  final item = items[index];
                                  return OfferCard(
                                    item: item,
                                    onTap: () => Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) =>
                                            MenuItemDetailScreen(item: item),
                                      ),
                                    ),
                                  );
                                },
                              ),
                        loading: () =>
                            const Center(child: CircularProgressIndicator()),
                        error: (_, __) => AppErrorView(
                          title: 'No pudimos cargar las ofertas',
                          compact: true,
                          onRetry: () => ref.invalidate(featuredItemsProvider),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xl),

                    // ---------- Restaurantes ----------
                    const _SectionTitle('Restaurantes'),
                    const SizedBox(height: AppSpacing.md),
                    SizedBox(
                      height: 196,
                      child: restaurantsAsync.when(
                        data: (restaurants) => restaurants.isEmpty
                            ? const AppEmptyView(
                                icon: Icons.storefront_outlined,
                                title: 'No se encontraron restaurantes',
                                compact: true,
                              )
                            : ListView.builder(
                                scrollDirection: Axis.horizontal,
                                itemCount: restaurants.length,
                                itemBuilder: (_, index) {
                                  final r = restaurants[index];
                                  return RestaurantCard(
                                    restaurant: r,
                                    onTap: () => Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) =>
                                            RestaurantDetailScreen(
                                              restaurant: r,
                                            ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                        loading: () =>
                            const Center(child: CircularProgressIndicator()),
                        error: (_, __) => AppErrorView(
                          title: 'No pudimos cargar los restaurantes',
                          compact: true,
                          onRetry: () => ref.invalidate(restaurantsProvider),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xl),

                    // ---------- Platillos ----------
                    const _SectionTitle('Platillos populares'),
                    const SizedBox(height: AppSpacing.md),
                  ],
                ),
              ),
            ),
            menuItemsAsync.when(
              data: (items) => items.isEmpty
                  ? SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.xl),
                        child: AppEmptyView(
                          icon: Icons.fastfood_outlined,
                          title: 'No se encontraron platillos',
                          subtitle: hasQuery
                              ? 'Prueba con otro término de búsqueda.'
                              : null,
                          actionLabel: hasQuery ? 'Limpiar búsqueda' : null,
                          onAction: hasQuery ? onClearSearch : null,
                        ),
                      ),
                    )
                  : SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.lg,
                        0,
                        AppSpacing.lg,
                        AppSpacing.xl,
                      ),
                      sliver: SliverList.builder(
                        itemCount: items.length,
                        itemBuilder: (_, index) {
                          final item = items[index];
                          return MenuItemCard(
                            item: item,
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) =>
                                    MenuItemDetailScreen(item: item),
                              ),
                            ),
                          );
                        },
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
                  title: 'No pudimos cargar los platillos',
                  onRetry: () => ref.invalidate(allMenuItemsProvider),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Theme.of(context)
          .textTheme
          .titleMedium
          ?.copyWith(fontWeight: FontWeight.w700),
    );
  }
}
