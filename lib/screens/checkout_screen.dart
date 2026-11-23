import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_theme.dart';
import '../core/formatters.dart';
import '../core/stripe_config.dart';
import '../models/order_receipt.dart';
import '../models/tracking_models.dart';
import '../providers/cart_provider.dart';
import '../providers/checkout_provider.dart';
import '../widgets/app_state_views.dart';
import 'location_picker_screen.dart';
import 'receipt_screen.dart';

/// Resumen del pedido + dirección de entrega + botón de pago. El formulario de
/// tarjeta lo muestra Stripe (hoja de pago nativa), así los datos de la tarjeta
/// nunca pasan por nuestro código.
class CheckoutScreen extends ConsumerStatefulWidget {
  const CheckoutScreen({super.key});

  @override
  ConsumerState<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends ConsumerState<CheckoutScreen> {
  static const _opcionesPropina = [0.0, 10.0, 20.0, 30.0];

  DeliveryLocation? _dropoff;
  double _tip = 0;

  Future<void> _elegirUbicacion() async {
    final resultado = await Navigator.of(context).push<DeliveryLocation>(
      MaterialPageRoute(
        builder: (_) => LocationPickerScreen(initial: _dropoff),
      ),
    );
    if (resultado != null && mounted) {
      setState(() => _dropoff = resultado);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(cartProvider);
    final subtotal = ref.watch(cartTotalProvider);
    final total = subtotal + _tip;
    final checkout = ref.watch(checkoutControllerProvider);
    final cargando = checkout.isLoading;
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    ref.listen<AsyncValue<OrderReceipt?>>(checkoutControllerProvider,
        (previous, next) {
      if (next.hasError) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${next.error}')),
        );
        return;
      }

      final receipt = next.value;
      final terminoDePagar = (previous?.isLoading ?? false) && !next.isLoading;
      if (terminoDePagar && receipt != null) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => ReceiptScreen(receipt: receipt)),
        );
      }
    });

    return Scaffold(
      appBar: AppBar(title: const Text('Pagar pedido')),
      body: items.isEmpty
          ? const AppEmptyView(
              icon: Icons.shopping_cart_outlined,
              title: 'Tu carrito está vacío',
              subtitle: 'Agrega platillos antes de pasar al pago.',
            )
          : ListView(
              padding: const EdgeInsets.all(AppSpacing.lg),
              children: [
                // ---------- Dirección de entrega ----------
                Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.lg,
                      vertical: AppSpacing.xs,
                    ),
                    leading: Container(
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      decoration: BoxDecoration(
                        color: cs.primaryContainer,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                      ),
                      child: Icon(
                        Icons.location_on_outlined,
                        color: cs.onPrimaryContainer,
                      ),
                    ),
                    title: Text(
                      _dropoff == null
                          ? 'Dirección de entrega'
                          : _dropoff!.address,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      _dropoff == null
                          ? 'Elige el punto exacto en el mapa'
                          : 'Ubicación exacta fijada en el mapa',
                      style: textTheme.bodySmall?.copyWith(
                        color: _dropoff == null
                            ? cs.error
                            : Colors.green.shade700,
                      ),
                    ),
                    trailing: TextButton(
                      onPressed: cargando ? null : _elegirUbicacion,
                      child: Text(_dropoff == null ? 'Elegir' : 'Cambiar'),
                    ),
                    onTap: cargando ? null : _elegirUbicacion,
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),

                // ---------- Propina opcional ----------
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Propina para el repartidor',
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          'El 100% va directo a quien entrega tu pedido.',
                          style: textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        Wrap(
                          spacing: AppSpacing.sm,
                          runSpacing: AppSpacing.sm,
                          children: [
                            for (final opcion in _opcionesPropina)
                              ChoiceChip(
                                label: Text(
                                  opcion == 0
                                      ? '\$0'
                                      : '\$${opcion.toStringAsFixed(0)}',
                                ),
                                selected: _tip == opcion,
                                onSelected: cargando
                                    ? null
                                    : (_) => setState(() => _tip = opcion),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),

                // ---------- Resumen del pedido ----------
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Resumen del pedido',
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        for (final c in items)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: AppSpacing.xs,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: AppSpacing.sm,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: cs.surfaceContainerHighest,
                                    borderRadius:
                                        BorderRadius.circular(AppRadius.sm),
                                  ),
                                  child: Text(
                                    '${c.quantity}×',
                                    style: textTheme.labelMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: AppSpacing.sm),
                                Expanded(
                                  child: Text(
                                    c.menuItem.name,
                                    style: textTheme.bodyMedium,
                                  ),
                                ),
                                Text(
                                  formatoMoneda(c.totalPrice),
                                  style: textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        const Divider(height: AppSpacing.xl),
                        Row(
                          children: [
                            Text(
                              'Subtotal',
                              style: textTheme.bodyMedium?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              formatoMoneda(subtotal),
                              style: textTheme.bodyMedium,
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Row(
                          children: [
                            Text(
                              'Propina',
                              style: textTheme.bodyMedium?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              formatoMoneda(_tip),
                              style: textTheme.bodyMedium,
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Row(
                          children: [
                            Text(
                              'Total a pagar',
                              style: textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              '${formatoMoneda(total)} MXN',
                              style: textTheme.titleLarge?.copyWith(
                                color: cs.primary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                Container(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: cs.secondaryContainer.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.lock_outline,
                        size: 20,
                        color: cs.onSecondaryContainer,
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Text(
                          'Pago seguro. Tus datos de tarjeta los captura '
                          'directamente Stripe: esta app nunca ve ni guarda '
                          'tu número de tarjeta.',
                          style: textTheme.bodySmall?.copyWith(
                            color: cs.onSecondaryContainer,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
      bottomNavigationBar: items.isEmpty
          ? null
          : SafeArea(
              child: Container(
                padding: const EdgeInsets.all(AppSpacing.lg),
                decoration: BoxDecoration(
                  color: cs.surface,
                  border: Border(
                    top: BorderSide(
                      color: cs.outlineVariant.withValues(alpha: 0.5),
                    ),
                  ),
                ),
                child: FilledButton.icon(
                  onPressed: cargando ? null : _pagar,
                  icon: cargando
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: cs.onPrimary,
                          ),
                        )
                      : const Icon(Icons.lock_outline),
                  label: Text(
                    cargando
                        ? 'Procesando...'
                        : 'Pagar ${formatoMoneda(total)} MXN',
                  ),
                ),
              ),
            ),
    );
  }

  void _pagar() {
    final messenger = ScaffoldMessenger.of(context);

    if (_dropoff == null) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Selecciona tu dirección de entrega antes de pagar.'),
        ),
      );
      return;
    }

    if (!StripeConfig.plataformaSoportada) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'El pago con tarjeta solo está disponible en la app de Android o iOS.',
          ),
        ),
      );
      return;
    }
    if (!StripeConfig.estaConfigurado) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Falta la clave de Stripe: edita lib/core/stripe_config.dart.',
          ),
        ),
      );
      return;
    }

    ref
        .read(checkoutControllerProvider.notifier)
        .pay(dropoff: _dropoff, tip: _tip);
  }
}
