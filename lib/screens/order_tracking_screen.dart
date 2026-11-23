import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/app_theme.dart';
import '../core/supabase_client.dart';
import '../models/tracking_models.dart';
import '../providers/tracking_provider.dart';
import '../widgets/app_state_views.dart';

/// Seguimiento en vivo de un pedido con Google Maps.
/// La etapa llega en tiempo real desde `order_tracking`, las coordenadas GPS
/// del repartidor llegan vía Supabase Realtime Broadcast (`tracking:<order_id>`),
/// y la ruta por calles + ETA se obtienen desde la Edge Function `get-route`.
class OrderTrackingScreen extends ConsumerStatefulWidget {
  final String orderId;

  const OrderTrackingScreen({super.key, required this.orderId});

  @override
  ConsumerState<OrderTrackingScreen> createState() =>
      _OrderTrackingScreenState();
}

class _OrderTrackingScreenState extends ConsumerState<OrderTrackingScreen>
    with SingleTickerProviderStateMixin {
  GoogleMapController? _mapa;
  RealtimeChannel? _broadcastChannel;
  late final AnimationController _animController;

  bool _encuadrado = false;
  LatLng? _fromPos;
  LatLng? _toPos;
  LatLng? _currentPos;
  double _heading = 0;

  // Ruta real por calles (OSRM + fallback Haversine) y control de recálculo.
  RouteInfo? _route;
  LatLng? _ultimoOrigenRuta;
  String? _ultimaEtapaRuta;
  DateTime? _ultimoCalculoRuta;
  bool _calculandoRuta = false;

  // google_maps_flutter solo funciona en Android/iOS (no en Windows ni web sin configurar).
  bool get _mapaSoportado =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..addListener(_onAnimTick);

    _suscribirBroadcast();
  }

  void _suscribirBroadcast() {
    final channel = supabase.channel('tracking:${widget.orderId}');
    channel
        .onBroadcast(
          event: 'location',
          callback: (payload) {
            final lat = (payload['lat'] as num?)?.toDouble();
            final lng = (payload['lng'] as num?)?.toDouble();
            final heading = (payload['heading'] as num?)?.toDouble() ?? _heading;
            if (lat == null || lng == null || !mounted) return;
            _moverRepartidor(LatLng(lat, lng), heading);
          },
        )
        .subscribe();
    _broadcastChannel = channel;
  }

  void _onAnimTick() {
    if (_fromPos == null || _toPos == null || !mounted) return;
    final t = Curves.easeInOut.transform(_animController.value);
    setState(() {
      _currentPos = LatLng(
        _fromPos!.latitude + (_toPos!.latitude - _fromPos!.latitude) * t,
        _fromPos!.longitude + (_toPos!.longitude - _fromPos!.longitude) * t,
      );
    });
  }

  void _moverRepartidor(LatLng destino, double heading) {
    final actual = _currentPos;
    _heading = heading;
    if (actual == null) {
      setState(() => _currentPos = destino);
      return;
    }
    if (actual.latitude == destino.latitude &&
        actual.longitude == destino.longitude) {
      setState(() {});
      return;
    }
    _fromPos = actual;
    _toPos = destino;
    _animController.forward(from: 0);
  }

  /// Recalcula la ruta real por calles si cambió la etapa o si el origen se
  /// desplazó al menos 80 m (con mínimo 15 s entre llamadas a OSRM).
  void _actualizarRutaSiHaceFalta(OrderTracking t) {
    if (_calculandoRuta || t.isDelivered) return;

    final origen = (t.isActiveDelivery && (_currentPos != null || t.hasCourierLocation))
        ? (_currentPos ?? _ll(t.courierPoint))
        : _ll(t.restaurantPoint);
    final destino =
        t.isAssigned ? _ll(t.restaurantPoint) : _ll(t.dropoffPoint);

    final ahora = DateTime.now();
    final cambioEtapa = _ultimaEtapaRuta != t.stage;
    final distanciaDesdeUltima = _ultimoOrigenRuta == null
        ? double.infinity
        : Geolocator.distanceBetween(
            _ultimoOrigenRuta!.latitude,
            _ultimoOrigenRuta!.longitude,
            origen.latitude,
            origen.longitude,
          );
    final pasoTiempo = _ultimoCalculoRuta == null ||
        ahora.difference(_ultimoCalculoRuta!) >= const Duration(seconds: 15);

    if (!cambioEtapa && !(distanciaDesdeUltima >= 80 && pasoTiempo)) return;

    _calculandoRuta = true;
    _ultimaEtapaRuta = t.stage;
    _ultimoOrigenRuta = origen;
    _ultimoCalculoRuta = ahora;

    fetchStreetRoute(
      originLat: origen.latitude,
      originLng: origen.longitude,
      destLat: destino.latitude,
      destLng: destino.longitude,
    ).then((info) {
      _calculandoRuta = false;
      if (mounted && info != null && info.points.length >= 2) {
        setState(() => _route = info);
      }
    });
  }

  @override
  void dispose() {
    _animController.dispose();
    if (_broadcastChannel != null) {
      supabase.removeChannel(_broadcastChannel!);
    }
    _mapa?.dispose();
    super.dispose();
  }

  LatLng _ll(GeoPoint p) => LatLng(p.lat, p.lng);

  /// Ajusta la cámara para que se vean restaurante y destino.
  Future<void> _encuadrar(OrderTracking t) async {
    final a = t.restaurantPoint;
    final b = t.dropoffPoint;
    final bounds = LatLngBounds(
      southwest: LatLng(
        a.lat < b.lat ? a.lat : b.lat,
        a.lng < b.lng ? a.lng : b.lng,
      ),
      northeast: LatLng(
        a.lat > b.lat ? a.lat : b.lat,
        a.lng > b.lng ? a.lng : b.lng,
      ),
    );
    // Pequeña espera: en Android el mapa debe tener tamaño antes de animar la cámara.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    try {
      await _mapa?.animateCamera(CameraUpdate.newLatLngBounds(bounds, 80));
    } catch (_) {
      // Si aún no tiene tamaño, se queda con la cámara inicial.
    }
  }

  @override
  Widget build(BuildContext context) {
    final seguimiento = ref.watch(orderTrackingProvider(widget.orderId));

    // Sincroniza coordenadas de respaldo cuando llega una actualización de BD.
    ref.listen<AsyncValue<OrderTracking?>>(
      orderTrackingProvider(widget.orderId),
      (_, next) {
        final t = next.valueOrNull;
        if (t != null && t.hasCourierLocation && _currentPos == null) {
          _moverRepartidor(
            LatLng(t.courierLat!, t.courierLng!),
            t.courierHeadingOrZero,
          );
        }
      },
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Seguimiento del pedido')),
      body: seguimiento.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) => AppErrorView(
          title: 'No pudimos cargar el seguimiento',
          onRetry: () => ref.invalidate(orderTrackingProvider(widget.orderId)),
        ),
        data: (t) {
          if (t == null) {
            return const AppEmptyView(
              icon: Icons.schedule_outlined,
              title: 'Preparando tu seguimiento',
              subtitle:
                  'Tu pedido aún no tiene seguimiento activo. Vuelve a intentarlo en unos segundos.',
            );
          }

          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _actualizarRutaSiHaceFalta(t);
          });

          return Column(
            children: [
              Expanded(child: _mapaWidget(t)),
              _Panel(seguimiento: t, ruta: _route),
            ],
          );
        },
      ),
    );
  }

  Widget _mapaWidget(OrderTracking t) {
    if (!_mapaSoportado) {
      return const AppEmptyView(
        icon: Icons.map_outlined,
        title: 'Mapa disponible en móvil',
        subtitle:
            'Abre la app en Android o iOS para ver el recorrido en tiempo real.',
      );
    }

    final cs = Theme.of(context).colorScheme;
    final restaurante = _ll(t.restaurantPoint);
    final destino = _ll(t.dropoffPoint);
    final repartidor = _currentPos ?? _ll(t.courierPoint);
    final heading = _currentPos != null ? _heading : t.courierHeadingOrZero;

    final puntosPolilinea = _route != null && _route!.points.length >= 2
        ? [for (final p in _route!.points) _ll(p)]
        : [restaurante, destino];

    return GoogleMap(
      initialCameraPosition: CameraPosition(target: restaurante, zoom: 14),
      myLocationButtonEnabled: false,
      zoomControlsEnabled: false,
      markers: {
        Marker(
          markerId: const MarkerId('restaurante'),
          position: restaurante,
          infoWindow: InfoWindow(title: t.restaurantName ?? 'Restaurante'),
          icon:
              BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
        ),
        Marker(
          markerId: const MarkerId('destino'),
          position: destino,
          infoWindow:
              InfoWindow(title: 'Tu entrega', snippet: t.dropoffAddress),
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
        ),
        if (t.isActiveDelivery)
          Marker(
            markerId: const MarkerId('repartidor'),
            position: repartidor,
            rotation: heading,
            flat: true,
            anchor: const Offset(0.5, 0.5),
            infoWindow: const InfoWindow(title: 'Tu repartidor'),
            icon: BitmapDescriptor.defaultMarkerWithHue(
              BitmapDescriptor.hueOrange,
            ),
          ),
      },
      polylines: {
        Polyline(
          polylineId: const PolylineId('ruta'),
          points: puntosPolilinea,
          color: cs.primary,
          width: 5,
        ),
      },
      onMapCreated: (c) {
        _mapa = c;
        if (!_encuadrado) {
          _encuadrado = true;
          _encuadrar(t);
        }
      },
    );
  }
}

/// Panel inferior: etapa actual, ETA/distancia real, barra de 5 estados y repartidor.
class _Panel extends ConsumerWidget {
  final OrderTracking seguimiento;
  final RouteInfo? ruta;

  const _Panel({required this.seguimiento, required this.ruta});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = seguimiento;
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final indiceActual = OrderStage.all.indexOf(t.stage);
    final ahora = DateTime.now();

    final repartidorAsync = t.courierId != null
        ? ref.watch(assignedCourierProvider(t.orderId))
        : null;

    final etaTexto = ruta != null
        ? '~${ruta!.durationMin} min · ${ruta!.distanceKm.toStringAsFixed(1)} km'
        : '~${t.minutosRestantes(ahora)} min';

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadius.lg),
        ),
        border: Border(
          top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
        ),
        boxShadow: [
          BoxShadow(
            blurRadius: 12,
            offset: const Offset(0, -2),
            color: cs.shadow.withValues(alpha: 0.12),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      OrderStage.description(t.stage),
                      style: textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (!t.isDelivered)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                        vertical: AppSpacing.xs,
                      ),
                      decoration: BoxDecoration(
                        color: cs.primaryContainer,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                      ),
                      child: Text(
                        etaTexto,
                        style: textTheme.labelMedium?.copyWith(
                          color: cs.onPrimaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ),
              if (t.restaurantName != null) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'De ${t.restaurantName}',
                  style: textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
              if (t.dropoffAddress != null)
                Text(
                  'Entrega: ${t.dropoffAddress}',
                  style: textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              const SizedBox(height: AppSpacing.lg),

              // Barra visual de los 5 estados.
              _BarraEtapas(indiceActual: indiceActual, entregado: t.isDelivered),

              // Tarjeta del repartidor asignado (vía RPC `get_assigned_courier`).
              if (repartidorAsync != null)
                repartidorAsync.maybeWhen(
                  data: (repartidor) => repartidor == null
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(top: AppSpacing.lg),
                          child: _TarjetaRepartidor(repartidor: repartidor),
                        ),
                  orElse: () => const SizedBox.shrink(),
                ),

              if (t.usaCoordenadasDeRespaldo)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(
                    'Ubicación aproximada del restaurante.',
                    style: textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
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

class _BarraEtapas extends StatelessWidget {
  final int indiceActual;
  final bool entregado;

  const _BarraEtapas({required this.indiceActual, required this.entregado});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      children: [
        Row(
          children: [
            for (var i = 0; i < OrderStage.all.length; i++) ...[
              Expanded(
                child: Container(
                  height: 6,
                  decoration: BoxDecoration(
                    color: i <= indiceActual || entregado
                        ? (entregado ? Colors.green.shade600 : cs.primary)
                        : cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                ),
              ),
              if (i < OrderStage.all.length - 1)
                const SizedBox(width: AppSpacing.xs),
            ],
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            for (var i = 0; i < OrderStage.all.length; i++)
              Expanded(
                child: Text(
                  OrderStage.label(OrderStage.all[i]),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    color: i == indiceActual
                        ? cs.primary
                        : (i < indiceActual || entregado
                            ? cs.onSurface
                            : cs.onSurfaceVariant),
                    fontWeight: i == indiceActual
                        ? FontWeight.w700
                        : FontWeight.normal,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _TarjetaRepartidor extends StatelessWidget {
  final AssignedCourier repartidor;

  const _TarjetaRepartidor({required this.repartidor});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final detalleVehiculo = [
      repartidor.vehicleLabel,
      if (repartidor.plate != null && repartidor.plate!.isNotEmpty)
        'Placas ${repartidor.plate}',
    ].join(' · ');

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: cs.primaryContainer,
              foregroundColor: cs.onPrimaryContainer,
              child: const Icon(Icons.delivery_dining_outlined),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    repartidor.fullName,
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (detalleVehiculo.isNotEmpty)
                    Text(
                      detalleVehiculo,
                      style: textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
