import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/formatters.dart';
import '../models/courier_models.dart';

enum _PeriodoGanancia { hoy, semana, mes }

/// Tarjeta reutilizable de desglose de ganancias con selector Hoy / Semana / Mes.
class EarningsBreakdownCard extends StatefulWidget {
  final EarningsSummary summary;

  const EarningsBreakdownCard({super.key, required this.summary});

  @override
  State<EarningsBreakdownCard> createState() => _EarningsBreakdownCardState();
}

class _EarningsBreakdownCardState extends State<EarningsBreakdownCard> {
  _PeriodoGanancia _periodo = _PeriodoGanancia.hoy;

  PeriodEarnings get _datos => switch (_periodo) {
        _PeriodoGanancia.hoy => widget.summary.today,
        _PeriodoGanancia.semana => widget.summary.week,
        _PeriodoGanancia.mes => widget.summary.month,
      };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final d = _datos;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<_PeriodoGanancia>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: _PeriodoGanancia.hoy, label: Text('Hoy')),
                ButtonSegment(
                  value: _PeriodoGanancia.semana,
                  label: Text('Semana'),
                ),
                ButtonSegment(value: _PeriodoGanancia.mes, label: Text('Mes')),
              ],
              selected: {_periodo},
              onSelectionChanged: (s) => setState(() => _periodo = s.first),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Total ganado',
              textAlign: TextAlign.center,
              style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              formatoMoneda(d.total),
              textAlign: TextAlign.center,
              style: textTheme.headlineMedium?.copyWith(
                color: cs.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            const Divider(height: 1),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: _Metrica(
                    etiqueta: 'Tarifa',
                    valor: formatoMoneda(d.earnings),
                  ),
                ),
                Expanded(
                  child: _Metrica(
                    etiqueta: 'Propinas',
                    valor: formatoMoneda(d.tip),
                  ),
                ),
                Expanded(
                  child: _Metrica(
                    etiqueta: 'Viajes',
                    valor: '${d.trips}',
                  ),
                ),
                Expanded(
                  child: _Metrica(
                    etiqueta: 'Distancia',
                    valor: '${d.distanceKm.toStringAsFixed(1)} km',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Metrica extends StatelessWidget {
  final String etiqueta;
  final String valor;

  const _Metrica({required this.etiqueta, required this.valor});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            valor,
            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          etiqueta,
          style: textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
        ),
      ],
    );
  }
}
