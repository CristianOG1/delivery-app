import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../core/app_theme.dart';
import '../models/tracking_models.dart';

/// Selector interactivo de dirección y punto exacto de entrega en Google Maps.
class LocationPickerScreen extends StatefulWidget {
  final DeliveryLocation? initial;

  const LocationPickerScreen({super.key, this.initial});

  @override
  State<LocationPickerScreen> createState() => _LocationPickerScreenState();
}

class _LocationPickerScreenState extends State<LocationPickerScreen> {
  static const _cdmx = LatLng(19.4326, -99.1332);

  late final TextEditingController _addressCtrl;
  GoogleMapController? _mapa;
  late LatLng _selected;
  bool _obteniendoGps = false;

  bool get _mapaSoportado =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    _addressCtrl = TextEditingController(text: widget.initial?.address ?? '');
    _selected = (widget.initial?.hasCoordinates == true)
        ? LatLng(widget.initial!.lat!, widget.initial!.lng!)
        : _cdmx;

    if (widget.initial?.hasCoordinates != true) {
      _centrarEnMiUbicacion(silencioso: true);
    }
  }

  @override
  void dispose() {
    _addressCtrl.dispose();
    _mapa?.dispose();
    super.dispose();
  }

  Future<void> _centrarEnMiUbicacion({bool silencioso = false}) async {
    setState(() => _obteniendoGps = true);
    try {
      final servicio = await Geolocator.isLocationServiceEnabled();
      if (!servicio) {
        if (!silencioso) {
          _aviso('Activa el GPS para usar tu ubicación actual.');
        }
        return;
      }

      var permiso = await Geolocator.checkPermission();
      if (permiso == LocationPermission.denied) {
        permiso = await Geolocator.requestPermission();
      }
      if (permiso == LocationPermission.denied ||
          permiso == LocationPermission.deniedForever) {
        if (!silencioso) {
          _aviso('Sin permiso de ubicación. Mueve el pin manualmente en el mapa.');
        }
        return;
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );
      if (!mounted) return;
      final destino = LatLng(pos.latitude, pos.longitude);
      setState(() => _selected = destino);
      await _mapa?.animateCamera(CameraUpdate.newLatLngZoom(destino, 16));
    } catch (_) {
      if (!silencioso) {
        _aviso('No pudimos obtener tu ubicación actual.');
      }
    } finally {
      if (mounted) setState(() => _obteniendoGps = false);
    }
  }

  void _aviso(String texto) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texto)));
  }

  void _confirmar() {
    final direccion = _addressCtrl.text.trim();
    if (direccion.isEmpty) {
      _aviso('Escribe tu dirección o referencia de entrega.');
      return;
    }
    Navigator.of(context).pop(
      DeliveryLocation(
        address: direccion,
        lat: _selected.latitude,
        lng: _selected.longitude,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Ubicación de entrega')),
      body: Column(
        children: [
          Expanded(
            child: _mapaSoportado
                ? Stack(
                    alignment: Alignment.center,
                    children: [
                      GoogleMap(
                        initialCameraPosition: CameraPosition(
                          target: _selected,
                          zoom: 16,
                        ),
                        myLocationEnabled: false,
                        myLocationButtonEnabled: false,
                        zoomControlsEnabled: false,
                        onMapCreated: (c) => _mapa = c,
                        onCameraMove: (pos) => _selected = pos.target,
                      ),
                      // Pin fijo en el centro del mapa (el usuario mueve el mapa debajo).
                      IgnorePointer(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 36),
                          child: Icon(
                            Icons.location_pin,
                            size: 46,
                            color: cs.primary,
                          ),
                        ),
                      ),
                      Positioned(
                        top: AppSpacing.md,
                        left: AppSpacing.lg,
                        right: AppSpacing.lg,
                        child: Card(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.md,
                              vertical: AppSpacing.sm,
                            ),
                            child: Text(
                              'Mueve el mapa para colocar el pin en tu puerta',
                              textAlign: TextAlign.center,
                              style: textTheme.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        right: AppSpacing.lg,
                        bottom: AppSpacing.lg,
                        child: FloatingActionButton.small(
                          heroTag: 'btn_mi_ubicacion',
                          tooltip: 'Usar mi ubicación',
                          onPressed:
                              _obteniendoGps ? null : _centrarEnMiUbicacion,
                          child: _obteniendoGps
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.my_location_outlined),
                        ),
                      ),
                    ],
                  )
                : Center(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.xl),
                      child: Text(
                        'El mapa interactivo está disponible en Android e iOS. '
                        'Escribe tu dirección abajo para continuar.',
                        textAlign: TextAlign.center,
                        style: textTheme.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
          ),
          Container(
            decoration: BoxDecoration(
              color: cs.surface,
              border: Border(
                top: BorderSide(
                  color: cs.outlineVariant.withValues(alpha: 0.6),
                ),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _addressCtrl,
                      textCapitalization: TextCapitalization.sentences,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _confirmar(),
                      decoration: const InputDecoration(
                        labelText: 'Dirección y referencias',
                        hintText: 'Ej. Av. Reforma 123, Depto 4B',
                        prefixIcon: Icon(Icons.home_outlined),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    FilledButton.icon(
                      onPressed: _confirmar,
                      icon: const Icon(Icons.check_outlined),
                      label: const Text('Confirmar ubicación'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
