import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/app_theme.dart';
import '../core/formatters.dart';
import '../core/supabase_client.dart';
import '../models/tracking_models.dart';
import '../providers/courier_provider.dart';
import '../widgets/app_state_views.dart';
import '../widgets/earnings_breakdown_card.dart';
import 'courier_history_screen.dart';
import 'courier_register_screen.dart';

/// Panel principal del repartidor: conexión online/offline, despacho en vivo
/// de pedidos disponibles, viaje en curso con emisión GPS real, ganancias y accesos.
/// Si el usuario aún no es repartidor, muestra el registro.
class CourierDashboardScreen extends ConsumerStatefulWidget {
  const CourierDashboardScreen({super.key});

  @override
  ConsumerState<CourierDashboardScreen> createState() =>
      _CourierDashboardScreenState();
}

class _CourierDashboardScreenState
    extends ConsumerState<CourierDashboardScreen> {
  bool _cambiando = false;
  bool _procesandoPedido = false;

  // Estado del emisor GPS en vivo para el viaje activo.
  String? _gpsOrderId;
  RealtimeChannel? _broadcastChannel;
  StreamSubscription<Position>? _positionSub;
  DateTime? _ultimoBroadcast;
  DateTime? _ultimoRespaldoDb;
  String? _avisoGps;
  bool _gpsActivo = false;

  @override
  void dispose() {
    _detenerGps(notificar: false);
    super.dispose();
  }

  void _sincronizarGps(String? orderIdActivo) {
    if (orderIdActivo == _gpsOrderId) return;
    if (orderIdActivo == null) {
      _detenerGps();
      return;
    }
    _iniciarGps(orderIdActivo);
  }

  Future<void> _iniciarGps(String orderId) async {
    _detenerGps(notificar: false);
    _gpsOrderId = orderId;
    _avisoGps = null;

    final servicioActivo = await Geolocator.isLocationServiceEnabled();
    if (!servicioActivo) {
      if (mounted && _gpsOrderId == orderId) {
        setState(() {
          _gpsActivo = false;
          _avisoGps =
              'Activa el GPS de tu teléfono para compartir tu ubicación con el cliente.';
        });
      }
      return;
    }

    var permiso = await Geolocator.checkPermission();
    if (permiso == LocationPermission.denied) {
      permiso = await Geolocator.requestPermission();
    }
    if (permiso == LocationPermission.denied ||
        permiso == LocationPermission.deniedForever) {
      if (mounted && _gpsOrderId == orderId) {
        setState(() {
          _gpsActivo = false;
          _avisoGps = permiso == LocationPermission.deniedForever
              ? 'Permiso de ubicación denegado permanentemente. Habilítalo en ajustes.'
              : 'Se necesita permiso de ubicación para emitir tu recorrido en vivo.';
        });
      }
      return;
    }

    if (!mounted || _gpsOrderId != orderId) return;

    final channel = supabase.channel('tracking:$orderId');
    channel.subscribe();
    _broadcastChannel = channel;

    const configuracion = LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 10,
    );

    _positionSub = Geolocator.getPositionStream(
      locationSettings: configuracion,
    ).listen(
      (pos) => _enviarPosicion(orderId, pos),
      onError: (_) {
        if (mounted && _gpsOrderId == orderId) {
          setState(() {
            _gpsActivo = false;
            _avisoGps = 'No se pudo leer tu ubicación GPS.';
          });
        }
      },
    );

    if (mounted && _gpsOrderId == orderId) {
      setState(() {
        _gpsActivo = true;
        _avisoGps = null;
      });
    }
  }

  Future<void> _enviarPosicion(String orderId, Position pos) async {
    if (_gpsOrderId != orderId) return;
    final ahora = DateTime.now();
    final heading = pos.heading.isFinite && pos.heading >= 0 ? pos.heading : 0.0;

    // Broadcast en vivo cada ~3 segundos (o cada 10 m por distanceFilter).
    if (_ultimoBroadcast == null ||
        ahora.difference(_ultimoBroadcast!) >= const Duration(seconds: 3)) {
      _ultimoBroadcast = ahora;
      try {
        await _broadcastChannel?.sendBroadcastMessage(
          event: 'location',
          payload: {
            'lat': pos.latitude,
            'lng': pos.longitude,
            'heading': heading,
          },
        );
      } catch (_) {
        // Error transitorio de red: se reintenta en la siguiente lectura GPS.
      }
    }

    // Respaldo en BD (solo las 3 columnas permitidas por GRANT) cada ~20 segundos.
    if (_ultimoRespaldoDb == null ||
        ahora.difference(_ultimoRespaldoDb!) >= const Duration(seconds: 20)) {
      _ultimoRespaldoDb = ahora;
      try {
        await ref.read(courierProvider.notifier).updateCourierLocation(
              orderId: orderId,
              lat: pos.latitude,
              lng: pos.longitude,
              heading: heading,
            );
      } catch (_) {
        // Error transitorio de respaldo: el broadcast sigue operando.
      }
    }
  }

  void _detenerGps({bool notificar = true}) {
    _positionSub?.cancel();
    _positionSub = null;
    if (_broadcastChannel != null) {
      supabase.removeChannel(_broadcastChannel!);
      _broadcastChannel = null;
    }
    _gpsOrderId = null;
    _ultimoBroadcast = null;
    _ultimoRespaldoDb = null;
    if (notificar && mounted) {
      setState(() {
        _gpsActivo = false;
        _avisoGps = null;
      });
    } else {
      _gpsActivo = false;
      _avisoGps = null;
    }
  }

  Future<void> _alternarConexion(bool conectar) async {
    setState(() => _cambiando = true);
    try {
      if (!conectar) _detenerGps();
      await ref.read(courierProvider.notifier).setOnline(conectar);
    } catch (e) {
      _mostrarMensaje(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _cambiando = false);
    }
  }

  Future<void> _aceptarPedido(OrderTracking pedido) async {
    setState(() => _procesandoPedido = true);
    try {
      await ref.read(courierProvider.notifier).acceptOrder(pedido.orderId);
      _mostrarMensaje('¡Pedido aceptado! Dirígete al restaurante.');
    } catch (e) {
      _mostrarMensaje(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _procesandoPedido = false);
    }
  }

  Future<void> _avanzarEstado(OrderTracking pedido, String nuevoEstado) async {
    setState(() => _procesandoPedido = true);
    try {
      await ref
          .read(courierProvider.notifier)
          .advanceDeliveryStatus(pedido.orderId, nuevoEstado);
      if (nuevoEstado == OrderStage.delivered) {
        _detenerGps();
        var ganado = pedido.gananciaEstimada;
        try {
          final viajes = await ref.refresh(courierTripsProvider.future);
          if (viajes.isNotEmpty && viajes.first.isCompleted) {
            ganado = viajes.first.total;
          }
        } catch (_) {
          // Si falla el refresco inmediato, usamos la tarifa estimada.
        }
        _mostrarMensaje('¡Pedido entregado! Ganaste ${formatoMoneda(ganado)}.');
      }
    } catch (e) {
      _mostrarMensaje(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _procesandoPedido = false);
    }
  }

  void _mostrarMensaje(String texto) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texto)));
  }

  @override
  Widget build(BuildContext context) {
    final courier = ref.watch(courierProvider);
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return courier.when(
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (_, __) => Scaffold(
        appBar: AppBar(title: const Text('Panel de repartidor')),
        body: AppErrorView(
          title: 'No pudimos cargar tu perfil de repartidor',
          onRetry: () => ref.invalidate(courierProvider),
        ),
      ),
      data: (perfil) {
        if (perfil == null) return const CourierRegisterScreen();

        final conectado = perfil.isOnline;
        final enLineaAprobado = perfil.isApproved && conectado;
        final resumen = ref.watch(earningsSummaryProvider);
        final viajeActivoAsync =
            enLineaAprobado ? ref.watch(activeDeliveryProvider) : null;
        final disponiblesAsync =
            enLineaAprobado ? ref.watch(availableOrdersProvider) : null;
        final viajeActivo = viajeActivoAsync?.valueOrNull;

        // Sincroniza el emisor GPS según si hay un viaje activo en línea.
        final objetivoGps = enLineaAprobado ? viajeActivo?.orderId : null;
        if (objetivoGps != _gpsOrderId) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _sincronizarGps(objetivoGps);
          });
        }

        final puedeCambiar = !_cambiando && (perfil.isApproved || conectado);

        return Scaffold(
          appBar: AppBar(title: const Text('Panel de repartidor')),
          body: RefreshIndicator(
            onRefresh: () async {
              await ref.read(courierProvider.notifier).refresh();
              ref.invalidate(courierTripsProvider);
              ref.invalidate(courierDispatchProvider);
            },
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.lg),
              children: [
                // ---------- Encabezado y estado ----------
                Text(
                  'Hola, ${perfil.fullName}',
                  style: textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Align(
                  alignment: Alignment.centerLeft,
                  child: _EstadoCuenta(status: perfil.status),
                ),
                const SizedBox(height: AppSpacing.xl),

                // ---------- Tarjeta conectado / desconectado ----------
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(AppSpacing.sm),
                              decoration: BoxDecoration(
                                color: (conectado
                                        ? Colors.green
                                        : cs.onSurfaceVariant)
                                    .withValues(alpha: 0.14),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                conectado
                                    ? Icons.wifi_tethering
                                    : Icons.wifi_tethering_off_outlined,
                                color: conectado
                                    ? Colors.green.shade700
                                    : cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(width: AppSpacing.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    conectado ? 'Conectado' : 'Desconectado',
                                    style: textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    conectado
                                        ? 'Listo para recibir pedidos cercanos'
                                        : perfil.isApproved
                                            ? 'Activa tu disponibilidad para recibir pedidos'
                                            : 'Podrás conectarte cuando tu cuenta sea aprobada',
                                    style: textTheme.bodySmall?.copyWith(
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch(
                              value: conectado,
                              onChanged: puedeCambiar
                                  ? (v) => _alternarConexion(v)
                                  : null,
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.md),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: conectado
                                ? cs.error
                                : Colors.green.shade700,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: puedeCambiar
                              ? () => _alternarConexion(!conectado)
                              : null,
                          icon: _cambiando
                              ? const SizedBox(
                                  height: 18,
                                  width: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Icon(
                                  conectado
                                      ? Icons.power_settings_new_outlined
                                      : Icons.play_arrow_outlined,
                                ),
                          label: Text(
                            conectado ? 'Desconectarme' : 'Conectarme',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // ---------- Despacho en vivo (viaje activo o disponibles) ----------
                if (enLineaAprobado) ...[
                  const SizedBox(height: AppSpacing.lg),
                  if (viajeActivo != null)
                    _ViajeEnCursoCard(
                      viaje: viajeActivo,
                      procesando: _procesandoPedido,
                      gpsActivo: _gpsActivo,
                      avisoGps: _avisoGps,
                      onReintentarGps: () => _iniciarGps(viajeActivo.orderId),
                      onAvanzar: (nuevoEstado) =>
                          _avanzarEstado(viajeActivo, nuevoEstado),
                    )
                  else
                    _SeccionDisponibles(
                      disponiblesAsync: disponiblesAsync!,
                      procesando: _procesandoPedido,
                      onAceptar: _aceptarPedido,
                      onReintentar: () =>
                          ref.invalidate(courierDispatchProvider),
                    ),
                ],

                const SizedBox(height: AppSpacing.lg),

                // ---------- Desglose de ganancias (Hoy / Semana / Mes) ----------
                resumen.when(
                  loading: () => const Card(
                    child: Padding(
                      padding: EdgeInsets.all(AppSpacing.xl),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  ),
                  error: (_, __) => Card(
                    child: AppErrorView(
                      title: 'No pudimos cargar tus ganancias',
                      compact: true,
                      onRetry: () => ref.invalidate(courierTripsProvider),
                    ),
                  ),
                  data: (r) => EarningsBreakdownCard(summary: r),
                ),
                const SizedBox(height: AppSpacing.lg),

                // ---------- Accesos ----------
                Card(
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.history_outlined),
                        title: const Text('Historial de viajes y ganancias'),
                        trailing: const Icon(Icons.chevron_right_outlined),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const CourierHistoryScreen(),
                          ),
                        ),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.folder_outlined),
                        title: const Text('Mis documentos'),
                        trailing: const Icon(Icons.chevron_right_outlined),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const _DocumentosScreen(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ViajeEnCursoCard extends StatelessWidget {
  final OrderTracking viaje;
  final bool procesando;
  final bool gpsActivo;
  final String? avisoGps;
  final VoidCallback onReintentarGps;
  final ValueChanged<String> onAvanzar;

  const _ViajeEnCursoCard({
    required this.viaje,
    required this.procesando,
    required this.gpsActivo,
    required this.avisoGps,
    required this.onReintentarGps,
    required this.onAvanzar,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final (siguienteEstado, textoBoton, iconoBoton) = switch (viaje.stage) {
      OrderStage.assigned => (
          OrderStage.pickedUp,
          'Recogí el pedido',
          Icons.shopping_bag_outlined,
        ),
      OrderStage.pickedUp => (
          OrderStage.arriving,
          'Estoy llegando',
          Icons.near_me_outlined,
        ),
      _ => (
          OrderStage.delivered,
          'Marcar como entregado',
          Icons.check_circle_outline,
        ),
    };

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: BorderSide(color: cs.primary, width: 1.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.delivery_dining_outlined, color: cs.primary),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'Viaje en curso',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Text(
                    OrderStage.label(viaje.stage),
                    style: textTheme.labelSmall?.copyWith(
                      color: cs.onPrimaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              viaje.restaurantName ?? 'Pedido #${codigoCorto(viaje.orderId)}',
              style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            if (viaje.dropoffAddress != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  Icon(
                    Icons.location_on_outlined,
                    size: 16,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      viaje.dropoffAddress!,
                      style: textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            if (avisoGps != null)
              Container(
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: cs.errorContainer.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.location_off_outlined,
                      size: 18,
                      color: cs.onErrorContainer,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        avisoGps!,
                        style: textTheme.bodySmall?.copyWith(
                          color: cs.onErrorContainer,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: onReintentarGps,
                      child: const Text('Activar'),
                    ),
                  ],
                ),
              )
            else if (gpsActivo)
              Row(
                children: [
                  Icon(
                    Icons.gps_fixed_outlined,
                    size: 16,
                    color: Colors.green.shade700,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Text(
                    'Compartiendo ubicación en vivo',
                    style: textTheme.bodySmall?.copyWith(
                      color: Colors.green.shade700,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            const SizedBox(height: AppSpacing.lg),
            FilledButton.icon(
              onPressed: procesando ? null : () => onAvanzar(siguienteEstado),
              icon: procesando
                  ? SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: cs.onPrimary,
                      ),
                    )
                  : Icon(iconoBoton),
              label: Text(textoBoton),
            ),
          ],
        ),
      ),
    );
  }
}

class _SeccionDisponibles extends StatelessWidget {
  final AsyncValue<List<OrderTracking>> disponiblesAsync;
  final bool procesando;
  final ValueChanged<OrderTracking> onAceptar;
  final VoidCallback onReintentar;

  const _SeccionDisponibles({
    required this.disponiblesAsync,
    required this.procesando,
    required this.onAceptar,
    required this.onReintentar,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Pedidos disponibles',
          style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: AppSpacing.md),
        disponiblesAsync.when(
          loading: () => const Card(
            child: Padding(
              padding: EdgeInsets.all(AppSpacing.xl),
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
          error: (_, __) => Card(
            child: AppErrorView(
              title: 'No pudimos cargar los pedidos disponibles',
              compact: true,
              onRetry: onReintentar,
            ),
          ),
          data: (lista) {
            if (lista.isEmpty) {
              return const Card(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
                  child: AppEmptyView(
                    icon: Icons.inbox_outlined,
                    title: 'Sin pedidos disponibles por ahora',
                    compact: true,
                  ),
                ),
              );
            }

            return Column(
              children: [
                for (final pedido in lista)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.md),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.lg),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.storefront_outlined,
                                  size: 20,
                                  color: cs.primary,
                                ),
                                const SizedBox(width: AppSpacing.sm),
                                Expanded(
                                  child: Text(
                                    pedido.restaurantName ??
                                        'Pedido #${codigoCorto(pedido.orderId)}',
                                    style: textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                Text(
                                  '#${codigoCorto(pedido.orderId)}',
                                  style: textTheme.labelSmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.sm,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.green.withValues(alpha: 0.14),
                                  borderRadius:
                                      BorderRadius.circular(AppRadius.sm),
                                ),
                                child: Text(
                                  pedido.distanciaEstimadaKm > 0
                                      ? '~${formatoMoneda(pedido.gananciaEstimada)} · ${pedido.distanciaEstimadaKm.toStringAsFixed(1)} km'
                                      : '~${formatoMoneda(pedido.gananciaEstimada)}',
                                  style: textTheme.labelMedium?.copyWith(
                                    color: Colors.green.shade800,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                            if (pedido.dropoffAddress != null) ...[
                              const SizedBox(height: AppSpacing.xs),
                              Text(
                                'Entrega: ${pedido.dropoffAddress}',
                                style: textTheme.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                            const SizedBox(height: AppSpacing.md),
                            FilledButton.icon(
                              onPressed:
                                  procesando ? null : () => onAceptar(pedido),
                              icon: const Icon(Icons.check_outlined),
                              label: const Text('Aceptar pedido'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Reutiliza la sección de documentos del registro (ya hay perfil, así que
/// `CourierRegisterScreen` muestra directamente el paso 2).
class _DocumentosScreen extends StatelessWidget {
  const _DocumentosScreen();

  @override
  Widget build(BuildContext context) => const CourierRegisterScreen();
}

class _EstadoCuenta extends StatelessWidget {
  final String status;

  const _EstadoCuenta({required this.status});

  @override
  Widget build(BuildContext context) {
    final (texto, color, icono) = switch (status) {
      'approved' => (
          'Cuenta aprobada',
          Colors.green.shade700,
          Icons.verified_outlined,
        ),
      'rejected' => (
          'Solicitud rechazada',
          Colors.red.shade700,
          Icons.error_outline,
        ),
      _ => (
          'Cuenta en revisión',
          Colors.orange.shade800,
          Icons.hourglass_top_outlined,
        ),
    };

    return Container(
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
          Icon(icono, size: 15, color: color),
          const SizedBox(width: 6),
          Text(
            texto,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ],
      ),
    );
  }
}
