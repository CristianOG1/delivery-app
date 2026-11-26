import 'package:delivery_app/main.dart';
import 'package:delivery_app/models/app_user.dart';
import 'package:delivery_app/providers/auth_provider.dart';
import 'package:delivery_app/providers/catalog_provider.dart';
import 'package:delivery_app/providers/tracking_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('AuthGate muestra LoginScreen cuando no hay sesión',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentUserProvider.overrideWithValue(null),
        ],
        child: const MyApp(),
      ),
    );
    await tester.pump();

    expect(find.text('Bienvenido de nuevo'), findsOneWidget);
    expect(find.text('Iniciar sesión'), findsOneWidget);
  });

  testWidgets('AuthGate muestra HomeScreen cuando hay sesión activa',
      (tester) async {
    final usuario = AppUser(
      id: 'user-1',
      email: 'ana@ejemplo.com',
      fullName: 'Ana Pérez',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentUserProvider.overrideWithValue(usuario),
          featuredItemsProvider.overrideWith((ref) async => []),
          restaurantsProvider.overrideWith((ref) async => []),
          allMenuItemsProvider.overrideWith((ref) async => []),
          myOrdersProvider.overrideWith((ref) async => []),
        ],
        child: const MyApp(),
      ),
    );
    await tester.pump();

    expect(find.text('Hola, Ana'), findsOneWidget);
    expect(find.text('Ofertas para ti'), findsOneWidget);
  });
}
