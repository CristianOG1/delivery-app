import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_theme.dart';
import '../models/courier_models.dart';
import '../providers/courier_provider.dart';
import '../widgets/app_state_views.dart';

/// Registro de repartidores en dos pasos:
/// 1) formulario de datos personales y del vehículo,
/// 2) carga de licencia, identificación y seguro.
class CourierRegisterScreen extends ConsumerStatefulWidget {
  const CourierRegisterScreen({super.key});

  @override
  ConsumerState<CourierRegisterScreen> createState() =>
      _CourierRegisterScreenState();
}

class _CourierRegisterScreenState extends ConsumerState<CourierRegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nombreCtrl = TextEditingController();
  final _telefonoCtrl = TextEditingController();
  final _placaCtrl = TextEditingController();
  String _vehiculo = 'moto';
  bool _enviando = false;

  @override
  void dispose() {
    _nombreCtrl.dispose();
    _telefonoCtrl.dispose();
    _placaCtrl.dispose();
    super.dispose();
  }

  Future<void> _registrar() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _enviando = true);
    try {
      await ref.read(courierProvider.notifier).register(
            fullName: _nombreCtrl.text,
            phone: _telefonoCtrl.text,
            vehicleType: _vehiculo,
            plate: _placaCtrl.text,
          );
    } catch (e) {
      _mostrarError('No se pudo registrar: $e');
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  void _mostrarError(String mensaje) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(mensaje)));
  }

  @override
  Widget build(BuildContext context) {
    final courier = ref.watch(courierProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Registro de repartidor')),
      body: courier.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) => AppErrorView(
          title: 'No pudimos cargar tu registro',
          onRetry: () => ref.invalidate(courierProvider),
        ),
        data: (perfil) =>
            perfil == null ? _formulario() : _SeccionDocumentos(perfil: perfil),
      ),
    );
  }

  Widget _formulario() {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Paso 1 de 2 · Tus datos',
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Completa tu información personal y la de tu vehículo.',
              style: textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.sm),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: const LinearProgressIndicator(value: 0.5, minHeight: 6),
            ),
            const SizedBox(height: AppSpacing.xl),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      controller: _nombreCtrl,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Nombre completo',
                        prefixIcon: Icon(Icons.person_outlined),
                      ),
                      validator: (v) => (v == null || v.trim().length < 3)
                          ? 'Escribe tu nombre completo'
                          : null,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    TextFormField(
                      controller: _telefonoCtrl,
                      keyboardType: TextInputType.phone,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Teléfono (10 dígitos)',
                        prefixIcon: Icon(Icons.phone_outlined),
                      ),
                      validator: (v) {
                        final digitos = (v ?? '').replaceAll(RegExp(r'\D'), '');
                        return digitos.length == 10
                            ? null
                            : 'Escribe un teléfono de 10 dígitos';
                      },
                    ),
                    const SizedBox(height: AppSpacing.md),
                    DropdownButtonFormField<String>(
                      initialValue: _vehiculo,
                      decoration: const InputDecoration(
                        labelText: 'Tipo de vehículo',
                        prefixIcon: Icon(Icons.two_wheeler_outlined),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'bicicleta',
                          child: Text('Bicicleta'),
                        ),
                        DropdownMenuItem(
                          value: 'moto',
                          child: Text('Motocicleta'),
                        ),
                        DropdownMenuItem(value: 'auto', child: Text('Auto')),
                      ],
                      onChanged: (v) =>
                          setState(() => _vehiculo = v ?? 'moto'),
                    ),
                    if (_vehiculo != 'bicicleta') ...[
                      const SizedBox(height: AppSpacing.md),
                      TextFormField(
                        controller: _placaCtrl,
                        textCapitalization: TextCapitalization.characters,
                        textInputAction: TextInputAction.done,
                        decoration: const InputDecoration(
                          labelText: 'Placa',
                          prefixIcon: Icon(Icons.badge_outlined),
                        ),
                        validator: (v) => (v == null || v.trim().length < 5)
                            ? 'Escribe la placa del vehículo'
                            : null,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            FilledButton(
              onPressed: _enviando ? null : _registrar,
              child: _enviando
                  ? SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: cs.onPrimary,
                      ),
                    )
                  : const Text('Continuar'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Paso 2: documentos requeridos y estado de la revisión.
class _SeccionDocumentos extends ConsumerStatefulWidget {
  final Courier perfil;

  const _SeccionDocumentos({required this.perfil});

  @override
  ConsumerState<_SeccionDocumentos> createState() => _SeccionDocumentosState();
}

class _SeccionDocumentosState extends ConsumerState<_SeccionDocumentos> {
  static const _maxBytes = 5 * 1024 * 1024; // 5 MB
  final Set<String> _subiendo = {};

  Future<void> _subir(String tipo) async {
    final resultado = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'pdf'],
      withData: true,
    );
    if (resultado == null || resultado.files.isEmpty) return;

    final archivo = resultado.files.first;
    if (archivo.size > _maxBytes) {
      _mensaje('El archivo pesa más de 5 MB');
      return;
    }

    setState(() => _subiendo.add(tipo));
    try {
      await ref.read(courierDocumentsProvider.notifier).upload(tipo, archivo);
      _mensaje('${CourierDocType.label(tipo)} enviado a revisión');
    } catch (e) {
      _mensaje('No se pudo subir el archivo: $e');
    } finally {
      if (mounted) setState(() => _subiendo.remove(tipo));
    }
  }

  void _mensaje(String texto) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texto)));
  }

  @override
  Widget build(BuildContext context) {
    final docs = ref.watch(courierDocumentsProvider);
    final perfil = ref.watch(courierProvider).valueOrNull ?? widget.perfil;
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return docs.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, __) => AppErrorView(
        title: 'No pudimos cargar tus documentos',
        onRetry: () => ref.invalidate(courierDocumentsProvider),
      ),
      data: (mapa) {
        final completos = CourierDocType.all.every(mapa.containsKey);
        return RefreshIndicator(
          onRefresh: () async {
            await ref.read(courierProvider.notifier).refresh();
            ref.invalidate(courierDocumentsProvider);
          },
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              Text(
                'Paso 2 de 2 · Documentos',
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Sube una foto clara o un PDF (máx. 5 MB) de cada documento.',
                style:
                    textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: AppSpacing.sm),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: const LinearProgressIndicator(value: 1.0, minHeight: 6),
              ),
              const SizedBox(height: AppSpacing.lg),
              _BannerEstado(perfil: perfil, documentosCompletos: completos),
              const SizedBox(height: AppSpacing.lg),
              for (final tipo in CourierDocType.all)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.md),
                  child: _TarjetaDocumento(
                    tipo: tipo,
                    documento: mapa[tipo],
                    subiendo: _subiendo.contains(tipo),
                    onSubir: () => _subir(tipo),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _BannerEstado extends StatelessWidget {
  final Courier perfil;
  final bool documentosCompletos;

  const _BannerEstado({
    required this.perfil,
    required this.documentosCompletos,
  });

  @override
  Widget build(BuildContext context) {
    late final IconData icono;
    late final Color color;
    late final String texto;

    if (perfil.isApproved) {
      icono = Icons.verified_outlined;
      color = Colors.green.shade700;
      texto = '¡Tu cuenta está aprobada! Ya puedes conectarte.';
    } else if (perfil.status == 'rejected') {
      icono = Icons.error_outline;
      color = Colors.red.shade700;
      texto =
          'Tu solicitud fue rechazada. Revisa tus documentos y vuelve a subirlos.';
    } else if (!documentosCompletos) {
      icono = Icons.upload_file_outlined;
      color = Colors.orange.shade800;
      texto = 'Sube los tres documentos para que revisemos tu solicitud.';
    } else {
      icono = Icons.hourglass_top_outlined;
      color = Colors.blue.shade700;
      texto =
          'Tus documentos están en revisión. Desliza hacia abajo para actualizar.';
    }

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(icono, color: color),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              texto,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

class _TarjetaDocumento extends StatelessWidget {
  final String tipo;
  final CourierDocument? documento;
  final bool subiendo;
  final VoidCallback onSubir;

  const _TarjetaDocumento({
    required this.tipo,
    required this.documento,
    required this.subiendo,
    required this.onSubir,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final (etiqueta, color) = switch (documento?.status) {
      null => ('Sin subir', cs.onSurfaceVariant),
      'approved' => ('Aprobado', Colors.green.shade700),
      'rejected' => ('Rechazado', Colors.red.shade700),
      _ => ('En revisión', Colors.orange.shade800),
    };

    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.xs,
        ),
        leading: Container(
          padding: const EdgeInsets.all(AppSpacing.sm),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: Icon(
            documento == null
                ? Icons.description_outlined
                : Icons.task_outlined,
            color: color,
          ),
        ),
        title: Text(
          CourierDocType.label(tipo),
          style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          etiqueta,
          style: textTheme.labelMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
        trailing: subiendo
            ? const SizedBox(
                height: 24,
                width: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : FilledButton.tonal(
                onPressed: onSubir,
                child: Text(documento == null ? 'Subir' : 'Reemplazar'),
              ),
      ),
    );
  }
}
