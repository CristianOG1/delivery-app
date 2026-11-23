import 'dart:math' as math;

/// Etapas del pedido que ve el cliente y gestiona el repartidor.
class OrderStage {
  static const preparing = 'preparing';
  static const assigned = 'assigned';
  static const pickedUp = 'picked_up';
  static const arriving = 'arriving';
  static const delivered = 'delivered';

  static const all = [preparing, assigned, pickedUp, arriving, delivered];

  static String label(String stage) {
    switch (stage) {
      case preparing:
        return 'Preparando';
      case assigned:
        return 'Asignado';
      case pickedUp:
        return 'En camino';
      case arriving:
        return 'Llegando';
      case delivered:
        return 'Entregado';
      default:
        return stage;
    }
  }

  static String description(String stage) {
    switch (stage) {
      case preparing:
        return 'Estamos preparando tu pedido';
      case assigned:
        return 'Repartidor asignado';
      case pickedUp:
        return 'Tu pedido va en camino';
      case arriving:
        return 'Tu repartidor está llegando';
      case delivered:
        return '¡Tu pedido fue entregado!';
      default:
        return stage;
    }
  }
}

/// Datos públicos del repartidor asignado (devueltos por `get_assigned_courier`).
class AssignedCourier {
  final String fullName;
  final String vehicleType;
  final String? plate;

  const AssignedCourier({
    required this.fullName,
    required this.vehicleType,
    this.plate,
  });

  String get vehicleLabel {
    switch (vehicleType) {
      case 'bicicleta':
        return 'Bicicleta';
      case 'moto':
        return 'Motocicleta';
      case 'auto':
        return 'Auto';
      default:
        return vehicleType;
    }
  }

  factory AssignedCourier.fromMap(Map<String, dynamic> map) => AssignedCourier(
        fullName: map['full_name'] as String,
        vehicleType: map['vehicle_type'] as String? ?? '',
        plate: map['plate'] as String?,
      );
}

/// Punto geográfico simple (para no depender de Google Maps en los modelos).
class GeoPoint {
  final double lat;
  final double lng;

  const GeoPoint(this.lat, this.lng);
}

/// Dirección y coordenadas exactas de entrega elegidas por el cliente.
class DeliveryLocation {
  final String address;
  final double? lat;
  final double? lng;

  const DeliveryLocation({
    required this.address,
    this.lat,
    this.lng,
  });

  bool get hasCoordinates => lat != null && lng != null;
}

/// Ruta real por calles devuelta por la Edge Function `get-route`.
class RouteInfo {
  final List<GeoPoint> points;
  final double distanceKm;
  final int durationMin;
  final bool isFallback;

  const RouteInfo({
    required this.points,
    required this.distanceKm,
    required this.durationMin,
    required this.isFallback,
  });

  factory RouteInfo.fromMap(Map<String, dynamic> map) {
    final rawPoints = map['points'] as List<dynamic>? ?? [];
    return RouteInfo(
      points: [
        for (final p in rawPoints)
          GeoPoint(
            ((p as Map)['lat'] as num).toDouble(),
            (p['lng'] as num).toDouble(),
          ),
      ],
      distanceKm: (map['distance_km'] as num?)?.toDouble() ?? 0,
      durationMin: (map['duration_min'] as num?)?.toInt() ?? 1,
      isFallback: map['is_fallback'] as bool? ?? false,
    );
  }
}

/// Distancia Haversine en kilómetros (redondeada a 2 decimales, igual que el backend).
double calcularDistanciaKm(
  double? lat1,
  double? lng1,
  double? lat2,
  double? lng2,
) {
  if (lat1 == null || lng1 == null || lat2 == null || lng2 == null) return 0;
  const r = 6371.0;
  double rad(double deg) => deg * math.pi / 180.0;
  final dLat = rad(lat2 - lat1);
  final dLng = rad(lng2 - lng1);
  final a = math.pow(math.sin(dLat / 2), 2) +
      math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLng / 2), 2);
  final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  return ((r * c) * 100).round() / 100;
}

/// Tarifa estimada del repartidor: base $25.00 + $6.00/km (mínimo $25.00).
double calcularTarifaRepartidor(double distanceKm) {
  final km = distanceKm < 0 ? 0.0 : distanceKm;
  final monto = math.max(25.0, 25.0 + 6.0 * km);
  return (monto * 100).round() / 100;
}

/// Punto de respaldo cuando un restaurante aún no tiene coordenadas
/// (centro de Ciudad de México). Pon `lat`/`lng` en `restaurants` para evitarlo.
const _puntoRespaldo = GeoPoint(19.4326, -99.1332);

/// Seguimiento de un pedido (fila de `order_tracking`).
class OrderTracking {
  final String orderId;
  final String stage; // preparing | assigned | picked_up | arriving | delivered
  final String? restaurantName;
  final double? restaurantLat;
  final double? restaurantLng;
  final String? dropoffAddress;
  final double? dropoffLat;
  final double? dropoffLng;
  final int etaMinutes;
  final DateTime? onTheWayAt;
  final String? courierId;
  final double? courierLat;
  final double? courierLng;
  final double? courierHeading;
  final DateTime? acceptedAt;
  final DateTime? pickedUpAt;

  const OrderTracking({
    required this.orderId,
    required this.stage,
    this.restaurantName,
    this.restaurantLat,
    this.restaurantLng,
    this.dropoffAddress,
    this.dropoffLat,
    this.dropoffLng,
    required this.etaMinutes,
    this.onTheWayAt,
    this.courierId,
    this.courierLat,
    this.courierLng,
    this.courierHeading,
    this.acceptedAt,
    this.pickedUpAt,
  });

  static DateTime? _parseFecha(dynamic raw) =>
      raw == null ? null : DateTime.parse(raw as String).toLocal();

  factory OrderTracking.fromMap(Map<String, dynamic> map) => OrderTracking(
        orderId: map['order_id'] as String,
        stage: map['stage'] as String,
        restaurantName: map['restaurant_name'] as String?,
        restaurantLat: (map['restaurant_lat'] as num?)?.toDouble(),
        restaurantLng: (map['restaurant_lng'] as num?)?.toDouble(),
        dropoffAddress: map['dropoff_address'] as String?,
        dropoffLat: (map['dropoff_lat'] as num?)?.toDouble(),
        dropoffLng: (map['dropoff_lng'] as num?)?.toDouble(),
        etaMinutes: (map['eta_minutes'] as num?)?.toInt() ?? 20,
        onTheWayAt: _parseFecha(map['on_the_way_at']),
        courierId: map['courier_id'] as String?,
        courierLat: (map['courier_lat'] as num?)?.toDouble(),
        courierLng: (map['courier_lng'] as num?)?.toDouble(),
        courierHeading: (map['courier_heading'] as num?)?.toDouble(),
        acceptedAt: _parseFecha(map['accepted_at']),
        pickedUpAt: _parseFecha(map['picked_up_at']),
      );

  bool get isPreparing => stage == OrderStage.preparing;
  bool get isAssigned => stage == OrderStage.assigned;
  bool get isPickedUp => stage == OrderStage.pickedUp;
  bool get isArriving => stage == OrderStage.arriving;
  bool get isDelivered => stage == OrderStage.delivered;

  /// Verdadero mientras un repartidor tiene el viaje en curso.
  bool get isActiveDelivery => isAssigned || isPickedUp || isArriving;

  /// Verdadero cuando el pedido ya fue recogido y va hacia el cliente.
  bool get isOnTheWay => isPickedUp || isArriving;

  bool get hasCourierLocation => courierLat != null && courierLng != null;

  /// Si faltan coordenadas del restaurante, se usa el punto de respaldo.
  bool get usaCoordenadasDeRespaldo =>
      restaurantLat == null || restaurantLng == null;

  GeoPoint get restaurantPoint => usaCoordenadasDeRespaldo
      ? _puntoRespaldo
      : GeoPoint(restaurantLat!, restaurantLng!);

  /// Coordenada real del repartidor; si aún no emite GPS, parte del restaurante.
  GeoPoint get courierPoint => hasCourierLocation
      ? GeoPoint(courierLat!, courierLng!)
      : restaurantPoint;

  double get courierHeadingOrZero => courierHeading ?? 0;

  /// Si no hay destino, se coloca un punto cercano (~1.5 km) al restaurante.
  GeoPoint get dropoffPoint {
    if (dropoffLat != null && dropoffLng != null) {
      return GeoPoint(dropoffLat!, dropoffLng!);
    }
    final r = restaurantPoint;
    return GeoPoint(r.lat + 0.010, r.lng + 0.012);
  }

  /// Distancia estimada (km) entre restaurante y destino.
  double get distanciaEstimadaKm => calcularDistanciaKm(
        restaurantLat,
        restaurantLng,
        dropoffLat,
        dropoffLng,
      );

  /// Ganancia base estimada del repartidor (sin propina).
  double get gananciaEstimada => calcularTarifaRepartidor(distanciaEstimadaKm);

  /// Progreso visual (0 a 1) a lo largo de las 5 etapas.
  double progreso(DateTime ahora) {
    final idx = OrderStage.all.indexOf(stage);
    if (idx <= 0) return 0.1;
    if (isDelivered) return 1.0;
    return ((idx + 1) / OrderStage.all.length).clamp(0.1, 1.0);
  }

  /// Minutos restantes estimados (mínimo 1 mientras va en camino).
  int minutosRestantes(DateTime ahora) {
    if (!isOnTheWay) return etaMinutes < 0 ? 0 : etaMinutes;
    final maxMin = etaMinutes <= 0 ? 1 : etaMinutes;
    final inicio = pickedUpAt ?? onTheWayAt;
    if (inicio == null) return maxMin;
    final totalSeg = Duration(minutes: maxMin).inSeconds;
    final pasado = ahora.difference(inicio).inSeconds;
    final avance = (pasado / totalSeg).clamp(0.0, 0.95);
    final restante = (1 - avance) * maxMin;
    return restante.ceil().clamp(1, maxMin);
  }
}

/// Pedido del cliente con su seguimiento (si ya está pagado).
class OrderSummary {
  final String id;
  final String status;
  final double total;
  final String currency;
  final DateTime createdAt;
  final List<String> itemNames;
  final OrderTracking? tracking;

  const OrderSummary({
    required this.id,
    required this.status,
    required this.total,
    required this.currency,
    required this.createdAt,
    required this.itemNames,
    this.tracking,
  });

  factory OrderSummary.fromMap(Map<String, dynamic> map) {
    // `order_tracking(*)` llega como objeto (relación 1 a 1) o como lista.
    final rawTracking = map['order_tracking'];
    Map<String, dynamic>? trackingMap;
    if (rawTracking is Map<String, dynamic>) {
      trackingMap = rawTracking;
    } else if (rawTracking is List && rawTracking.isNotEmpty) {
      trackingMap = rawTracking.first as Map<String, dynamic>;
    }

    final items = (map['order_items'] as List? ?? [])
        .map((i) => '${i['quantity']}× ${i['name']}')
        .toList();

    return OrderSummary(
      id: map['id'] as String,
      status: map['status'] as String,
      total: (map['total'] as num).toDouble(),
      currency: (map['currency'] as String?) ?? 'mxn',
      createdAt: DateTime.parse(map['created_at'] as String).toLocal(),
      itemNames: items,
      tracking: trackingMap == null ? null : OrderTracking.fromMap(trackingMap),
    );
  }
}
