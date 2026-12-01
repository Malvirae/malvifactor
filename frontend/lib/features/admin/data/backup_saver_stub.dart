import 'dart:typed_data';

Future<String> saveOrShareBackupFile({
  required String filename,
  required Uint8List bytes,
}) async {
  throw UnsupportedError(
    'Téléchargement de sauvegarde non supporté sur cette plateforme.',
  );
}
