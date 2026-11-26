import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_theme.dart';
import '../core/formatters.dart';
import '../models/courier_models.dart';
import '../providers/courier_provider.dart';
import '../widgets/app_state_views.dart';
import '../widgets/earnings_breakdown_card.dart';

/// Resumen de ganancias (hoy, semana, mes) e historial de viajes.
class CourierHistoryScreen extends ConsumerWidget {
  const CourierHistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final viajes = ref.watch(courierTripsProvider);
    final resumen = ref.watch(earningsSummaryProvider);
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Historial y ganancias')),
      body: viajes.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) => AppErrorView(
          title: 'No pudimos cargar tu historial',
          onRetry: () => ref.invalidate(courierTripsProvider),
        ),
        data: (lista) => RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(courierTripsProvider);
            await ref.read(courierTripsProvider.future);
          },
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.lg,
                  AppSpacing.lg,
                  AppSpacing.md,
                ),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (resumen.valueOrNull case final r?) ...[
                        EarningsBreakdownCard(summary: r),
                        const SizedBox(height: AppSpacing.xl),
                      ],
                      Text(
                        'Viajes recientes',
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (lista.isEmpty)
                const SliverToBoxAdapter(
                  child: AppEmptyView(
                    icon: Icons.directions_bike_outlined,
                    title: 'Aún no tienes viajes',
                    subtitle: 'Tus entregas completadas aparecerán aquí.',
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    0,
                    AppSpacing.lg,
                    AppSpacing.xl,
                  ),
                  sliver: SliverList.builder(
                    itemCount: lista.length,
                    itemBuilder: (_, index) => Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                      child: _TarjetaViaje(viaje: lista[index]),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TarjetaViaje extends StatelessWidget {
  final DeliveryTrip viaje;

  const _TarjetaViaje({required this.viaje});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final cancelado = !viaje.isCompleted;
    final estadoColor = cancelado ? cs.error : Colors.green.shade700;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: estadoColor.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: Icon(
                cancelado ? Icons.cancel_outlined : Icons.check_circle_outline,
                color: estadoColor,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    viaje.restaurantName,
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    viaje.dropoffAddress,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    '${formatoFecha(viaje.completedAt)} · ${viaje.distanceKm.toStringAsFixed(1)} km',
                    style: textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  if (!cancelado) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      viaje.tip > 0
                          ? 'Tarifa ${formatoMoneda(viaje.earnings)} · Propina ${formatoMoneda(viaje.tip)}'
                          : 'Tarifa ${formatoMoneda(viaje.earnings)}',
                      style: textTheme.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Text(
              cancelado ? 'Cancelado' : formatoMoneda(viaje.total),
              style: textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: cancelado ? cs.error : cs.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
