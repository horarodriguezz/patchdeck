import 'package:flutter/material.dart';

import '../../state/viewed_file.dart';
import '../common/quick_picker.dart';

/// Files of [all] that contain every word of [query] (case-insensitive),
/// best first: the file name matching the last word, then shorter paths.
List<String> filterFolderFiles(List<String> all, String query, {int limit = 200}) => [
  for (final i in filterPathIndices(all, query, limit: limit)) all[i],
];

/// "Ir a archivo" for the folder of the "Archivos" tab (Ctrl+P while a file
/// of it is open). Returns the chosen path relative to [root].
Future<String?> showFolderFilePicker(BuildContext context, String root) async {
  final files = listFolderFiles(root);
  final i = await showQuickPicker(
    context,
    items: files.then((all) => [for (final f in all) QuickPickItem(f)]),
    hint: 'Ir a archivo de la carpeta…',
  );
  return i == null ? null : (await files)[i];
}
