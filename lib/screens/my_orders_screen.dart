import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_theme.dart';
import '../core/formatters.dart';
import '../models/tracking_models.dart';
import '../providers/tracking_provider.dart';
import '../widgets/app_state_views.dart';
import 'order_tracking_screen.dart';

/// Lista de pedidos del cliente. Al tocar uno se abre su seguimiento.
class MyOrdersScreen extends ConsumerWidget {
  const MyOrdersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pedidos = ref.watch(myOrdersProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Mis pedidos')),
      body: pedidos.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) => AppErrorView(
          title: 'No pudimos cargar tus pedidos',
          onRetry: () => ref.invalidate(myOrdersProvider),
        ),
        data: (lista) => RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(myOrdersProvider);
            await ref.read(myOrdersProvider.future);
          },
          child: lista.isEmpty
              ? ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: const [
                    SizedBox(height: 80),
                    AppEmptyView(
                      icon: Icons.receipt_long_outlined,
                      title: 'Aún no tienes pedidos',
                      subtitle:
                          'Cuando realices una compra aparecerá aquí con su seguimiento en vivo.',
                    ),
                  ],
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  itemCount: lista.length,
                  separatorBuilder: (_, __) =>
                      const SizedBox(height: AppSpacing.md),
                  itemBuilder: (_, i) => _TarjetaPedido(pedido: lista[i]),
                ),
        ),
      ),
    );
  }
}

class _TarjetaPedido extends StatelessWidget {
  final OrderSummary pedido;

  const _TarjetaPedido({required this.pedido});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final etapa = pedido.tracking?.stage;
    final (texto, color, icono) = switch (etapa) {
      OrderStage.preparing => (
          'Preparando',
          Colors.orange.shade700,
          Icons.soup_kitchen_outlined,
        ),
      OrderStage.assigned => (
          'Asignado',
          Colors.indigo.shade600,
          Icons.person_pin_circle_outlined,
        ),
      OrderStage.pickedUp => (
          'En camino',
          Colors.blue.shade700,
          Icons.delivery_dining_outlined,
        ),
      OrderStage.arriving => (
          'Llegando',
          Colors.teal.shade700,
          Icons.near_me_outlined,
        ),
      OrderStage.delivered => (
          'Entregado',
          Colors.green.shade700,
          Icons.check_circle_outline,
        ),
      _ => ('Pagado', cs.onSurfaceVariant, Icons.receipt_outlined),
    };

    return Card(
      child: InkWell(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => OrderTrackingScreen(orderId: pedido.id),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      pedido.tracking?.restaurantName ??
                          'Pedido #${codigoCorto(pedido.id)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icono, size: 14, color: color),
                        const SizedBox(width: 4),
                        Text(
                          texto,
                          style: textTheme.labelSmall?.copyWith(
                            color: color,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (pedido.itemNames.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  pedido.itemNames.join(', '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Text(
                    formatoFecha(pedido.createdAt),
                    style: textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    formatoMoneda(pedido.total),
                    style: textTheme.titleSmall?.copyWith(
                      color: cs.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Icon(
                    Icons.chevron_right_outlined,
                    size: 18,
                    color: cs.onSurfaceVariant,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
