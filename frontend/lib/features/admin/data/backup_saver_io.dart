import 'dart:io';

import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

const MethodChannel _kBackupShareChannel =
    MethodChannel('com.etixel.malvifactor/backup_share');

Future<String> saveOrShareBackupFile({
  required String filename,
  required Uint8List bytes,
}) async {
  final safeName = filename.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');

  if (Platform.isAndroid) {
    final cacheDir = await getTemporaryDirectory();
    final file = File('${cacheDir.path}/$safeName');
    await file.writeAsBytes(bytes, flush: true);

    try {
      await _kBackupShareChannel.invokeMethod<void>(
        'shareFile',
        <String, String>{
          'path': file.path,
          'mimeType': 'application/gzip',
          'subject': safeName,
        },
      );
      return 'Sauvegarde prête à être partagée ($safeName).';
    } on PlatformException {
      await OpenFilex.open(file.path, type: 'application/gzip');
      return 'Sauvegarde enregistrée : ${file.path}';
    } on MissingPluginException {
      await OpenFilex.open(file.path, type: 'application/gzip');
      return 'Sauvegarde enregistrée : ${file.path}';
    }
  }

  final dir = Platform.isIOS
      ? await getApplicationDocumentsDirectory()
      : (await getDownloadsDirectory() ??
          await getApplicationDocumentsDirectory());
  final file = File('${dir.path}${Platform.pathSeparator}$safeName');
  await file.writeAsBytes(bytes, flush: true);
  return 'Sauvegarde enregistrée : ${file.path}';
}
