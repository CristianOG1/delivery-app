import 'package:delivery_app/core/formatters.dart';
import 'package:delivery_app/models/courier_models.dart';
import 'package:delivery_app/models/menu_item.dart';
import 'package:delivery_app/models/order_receipt.dart';
import 'package:delivery_app/models/tracking_models.dart';
import 'package:delivery_app/providers/cart_provider.dart';
import 'package:flutter_test/flutter_test.dart';

MenuItem _platillo(String id, String restaurantId, double price) => MenuItem(
      id: id,
      restaurantId: restaurantId,
      name: 'Platillo $id',
      price: price,
    );

void main() {
  group('CartNotifier', () {
    test('agrega, acumula, actualiza cantidad y vacía el carrito', () {
      final cart = CartNotifier();
      final taco = _platillo('m1', 'r1', 45);
      final agua = _platillo('m2', 'r1', 25);

      expect(cart.addItem(taco, quantity: 2), isTrue);
      expect(cart.addItem(taco, quantity: 1), isTrue);
      expect(cart.addItem(agua), isTrue);
      expect(cart.state.length, 2);
      expect(cart.state.first.quantity, 3);

      cart.updateQuantity('m1', 1);
      expect(cart.state.first.quantity, 1);

      cart.updateQuantity('m1', 0);
      expect(cart.state.length, 1);
      expect(cart.state.first.menuItem.id, 'm2');

      cart.clear();
      expect(cart.state, isEmpty);
    });

    test('impide mezclar restaurantes y permite reemplazar el carrito', () {
      final cart = CartNotifier();
      final deR1 = _platillo('m1', 'r1', 50);
      final deR2 = _platillo('m2', 'r2', 80);

      expect(cart.addItem(deR1), isTrue);
      expect(cart.esOtroRestaurante(deR2), isTrue);
      expect(cart.addItem(deR2), isFalse);
      expect(cart.state.length, 1);
      expect(cart.state.first.menuItem.id, 'm1');

      cart.replaceWith(deR2, quantity: 2);
      expect(cart.state.length, 1);
      expect(cart.state.first.menuItem.id, 'm2');
      expect(cart.state.first.quantity, 2);
    });
  });

  group('OrderTracking y despacho en vivo', () {
    test('mapea los 5 estados y campos de repartidor/GPS', () {
      expect(OrderStage.all, [
        OrderStage.preparing,
        OrderStage.assigned,
        OrderStage.pickedUp,
        OrderStage.arriving,
        OrderStage.delivered,
      ]);

      final tracking = OrderTracking.fromMap({
        'order_id': 'ord-vivo-1',
        'stage': 'picked_up',
        'restaurant_name': 'Pollería Centro',
        'restaurant_lat': 19.43,
        'restaurant_lng': -99.13,
        'eta_minutes': 15,
        'courier_id': 'courier-1',
        'courier_lat': 19.435,
        'courier_lng': -99.128,
        'courier_heading': 142.5,
        'accepted_at': '2026-05-10T12:00:00Z',
        'picked_up_at': '2026-05-10T12:05:00Z',
      });

      expect(tracking.isPickedUp, isTrue);
      expect(tracking.isActiveDelivery, isTrue);
      expect(tracking.isOnTheWay, isTrue);
      expect(tracking.hasCourierLocation, isTrue);
      expect(tracking.courierPoint.lat, 19.435);
      expect(tracking.courierHeadingOrZero, 142.5);
      expect(tracking.acceptedAt, isNotNull);
      expect(tracking.pickedUpAt, isNotNull);

      const sinGps = OrderTracking(
        orderId: 'ord-vivo-2',
        stage: OrderStage.assigned,
        restaurantLat: 19.43,
        restaurantLng: -99.13,
        etaMinutes: 20,
      );
      expect(sinGps.isActiveDelivery, isTrue);
      expect(sinGps.hasCourierLocation, isFalse);
      expect(sinGps.courierPoint.lat, 19.43);

      final repartidor = AssignedCourier.fromMap({
        'full_name': 'Carlos López',
        'vehicle_type': 'moto',
        'plate': 'ABC123',
      });
      expect(repartidor.fullName, 'Carlos López');
      expect(repartidor.vehicleLabel, 'Motocicleta');
      expect(repartidor.plate, 'ABC123');

      final ruta = RouteInfo.fromMap({
        'points': [
          {'lat': 19.43, 'lng': -99.13},
          {'lat': 19.44, 'lng': -99.12},
        ],
        'distance_km': 2.45,
        'duration_min': 8,
        'is_fallback': false,
      });
      expect(ruta.points.length, 2);
      expect(ruta.distanceKm, 2.45);
      expect(ruta.durationMin, 8);
      expect(ruta.isFallback, isFalse);

      const ubicacion = DeliveryLocation(
        address: 'Av. Reforma 123',
        lat: 19.4326,
        lng: -99.1332,
      );
      expect(ubicacion.hasCoordinates, isTrue);
    });

    test('calcula tiempo restante y protege etaMinutes <= 0', () {
      final ahora = DateTime(2026, 5, 10, 12, 10);

      final enCamino = OrderTracking(
        orderId: 'ord-1',
        stage: OrderStage.pickedUp,
        etaMinutes: 20,
        pickedUpAt: DateTime(2026, 5, 10, 12, 0),
      );
      expect(enCamino.minutosRestantes(ahora), 10);

      final etaCero = OrderTracking(
        orderId: 'ord-2',
        stage: OrderStage.arriving,
        etaMinutes: 0,
        pickedUpAt: DateTime(2026, 5, 10, 12, 0),
      );
      expect(etaCero.minutosRestantes(ahora), 1);

      final etaNegativo = OrderTracking(
        orderId: 'ord-3',
        stage: OrderStage.pickedUp,
        etaMinutes: -5,
        pickedUpAt: DateTime(2026, 5, 10, 12, 0),
      );
      expect(etaNegativo.minutosRestantes(ahora), 1);

      const preparandoNegativo = OrderTracking(
        orderId: 'ord-4',
        stage: OrderStage.preparing,
        etaMinutes: -3,
      );
      expect(preparandoNegativo.minutosRestantes(ahora), 0);
    });
  });

  group('EarningsSummary', () {
    test('suma solo viajes completados por hoy, semana y mes', () {
      // Miércoles 13 de mayo de 2026
      final ahora = DateTime(2026, 5, 13, 15, 0);
      DeliveryTrip viaje(
        String id,
        DateTime fecha,
        double earnings,
        double tip, {
        String status = 'completed',
      }) =>
          DeliveryTrip(
            id: id,
            restaurantName: 'Rest',
            dropoffAddress: 'Dir',
            distanceKm: 2.5,
            earnings: earnings,
            tip: tip,
            status: status,
            completedAt: fecha,
          );

      final resumen = EarningsSummary.fromTrips(
        [
          viaje('1', DateTime(2026, 5, 13, 10, 0), 50, 10), // hoy
          viaje('2', DateTime(2026, 5, 13, 11, 0), 40, 0, status: 'cancelled'),
          viaje('3', DateTime(2026, 5, 11, 18, 0), 70, 5), // lunes misma semana
          viaje('4', DateTime(2026, 5, 2, 12, 0), 100, 0), // mismo mes
          viaje('5', DateTime(2026, 4, 28, 12, 0), 200, 0), // mes anterior
        ],
        ahora,
      );

      expect(resumen.today.trips, 1);
      expect(resumen.today.earnings, 50);
      expect(resumen.today.tip, 10);
      expect(resumen.today.total, 60);
      expect(resumen.today.distanceKm, 2.5);

      expect(resumen.week.trips, 2);
      expect(resumen.week.earnings, 120);
      expect(resumen.week.tip, 15);
      expect(resumen.week.total, 135);
      expect(resumen.week.distanceKm, 5.0);

      expect(resumen.month.trips, 3);
      expect(resumen.month.earnings, 220);
      expect(resumen.month.tip, 15);
      expect(resumen.month.total, 235);
      expect(resumen.month.distanceKm, 7.5);
    });

    test('calcula distancia Haversine y tarifa estimada igual que el backend',
        () {
      expect(calcularDistanciaKm(null, -99.13, 19.44, -99.12), 0);
      expect(calcularTarifaRepartidor(0), 25.0);
      expect(calcularTarifaRepartidor(-2), 25.0);
      expect(calcularTarifaRepartidor(3.0), 43.0);

      // ~1.5 km en CDMX
      final dist = calcularDistanciaKm(19.4326, -99.1332, 19.4426, -99.1232);
      expect(dist, greaterThan(1.4));
      expect(dist, lessThan(1.7));

      const tracking = OrderTracking(
        orderId: 'ord-tarifa',
        stage: OrderStage.preparing,
        restaurantLat: 19.4326,
        restaurantLng: -99.1332,
        dropoffLat: 19.4426,
        dropoffLng: -99.1232,
        etaMinutes: 20,
      );
      expect(tracking.distanciaEstimadaKm, dist);
      expect(tracking.gananciaEstimada, calcularTarifaRepartidor(dist));
    });
  });

  group('OrderReceipt y formatters', () {
    test('formatea recibos con ID largo y corto sin lanzar RangeError', () {
      final reciboLargo = OrderReceipt.fromMap({
        'id': 'a1b2c3d4-e5f6-7890-abcd-ef1234567890',
        'total': 125.5,
        'currency': 'mxn',
        'created_at': '2026-05-10T18:30:00Z',
        'order_items': [
          {'name': 'Taco', 'unit_price': 25.1, 'quantity': 5},
        ],
      });
      expect(reciboLargo.number, 'A1B2C3D4');
      expect(reciboLargo.currency, 'MXN');
      expect(reciboLargo.items.single.subtotal, closeTo(125.5, 0.001));

      final reciboCorto = OrderReceipt.fromMap({
        'id': 'abc',
        'total': 50,
        'created_at': '2026-05-10T18:30:00Z',
      });
      expect(reciboCorto.number, 'ABC');
      expect(codigoCorto(''), '');
      expect(formatoMoneda(1234.5), '\$1,234.50');
      expect(formatoFecha(DateTime(2026, 5, 4, 9, 5)), '04/05/2026 09:05');
    });
  });
}
