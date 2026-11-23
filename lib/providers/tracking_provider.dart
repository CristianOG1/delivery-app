import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/supabase_client.dart';
import '../models/tracking_models.dart';

/// Pedidos pagados del cliente (más recientes primero), con su seguimiento.
final myOrdersProvider =
    FutureProvider.autoDispose<List<OrderSummary>>((ref) async {
  final user = supabase.auth.currentUser;
  if (user == null) return [];

  final filas = await supabase
      .from('orders')
      .select('*, order_items(*), order_tracking(*)')
      .eq('user_id', user.id)
      .neq('status', 'pending') // los pendientes son pagos sin completar
      .order('created_at', ascending: false)
      .limit(50);
  return filas.map<OrderSummary>(OrderSummary.fromMap).toList();
});

/// Seguimiento de un pedido en tiempo real: se actualiza solo cuando
/// cambia la etapa o el respaldo de ubicación en Supabase (Realtime).
final orderTrackingProvider =
    StreamProvider.autoDispose.family<OrderTracking?, String>((ref, orderId) {
  return supabase
      .from('order_tracking')
      .stream(primaryKey: ['order_id'])
      .eq('order_id', orderId)
      .map((filas) => filas.isEmpty ? null : OrderTracking.fromMap(filas.first));
});

/// Datos públicos del repartidor asignado al pedido (RPC `get_assigned_courier`).
final assignedCourierProvider = FutureProvider.autoDispose
    .family<AssignedCourier?, String>((ref, orderId) async {
  final res = await supabase.rpc(
    'get_assigned_courier',
    params: {'p_order_id': orderId},
  );
  if (res is List && res.isNotEmpty) {
    return AssignedCourier.fromMap(Map<String, dynamic>.from(res.first as Map));
  }
  if (res is Map<String, dynamic>) {
    return AssignedCourier.fromMap(res);
  }
  return null;
});

/// Consulta la Edge Function `get-route` (OSRM + fallback Haversine) para obtener
/// la polilínea real por calles, distancia y ETA. Devuelve `null` ante error de red.
Future<RouteInfo?> fetchStreetRoute({
  required double originLat,
  required double originLng,
  required double destLat,
  required double destLng,
}) async {
  try {
    final res = await supabase.functions.invoke(
      'get-route',
      body: {
        'origin_lat': originLat,
        'origin_lng': originLng,
        'dest_lat': destLat,
        'dest_lng': destLng,
      },
    );
    if (res.data is Map<String, dynamic>) {
      return RouteInfo.fromMap(res.data as Map<String, dynamic>);
    }
    return null;
  } catch (_) {
    return null;
  }
}
