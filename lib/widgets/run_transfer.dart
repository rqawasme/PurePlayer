import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/track.dart';
import '../providers/transfer_providers.dart';

/// Runs an import or export and says how it went. [action] returns what to say,
/// or null when the user backed out.
Future<void> runTransfer(
  BuildContext context,
  Future<String?> Function() action,
) async {
  final messenger = ScaffoldMessenger.of(context);
  String? message;
  try {
    message = await action();
  } on FormatException catch (error) {
    message = error.message;
  } on PlatformException catch (error) {
    message = error.message ?? 'Something went wrong with that file.';
  }
  if (message == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

String describeImport(ImportResult result) {
  final added = '${result.name}: ${trackCountLabel(result.added)} added';
  return result.missing == 0
      ? added
      : '$added, ${result.missing} not on this phone';
}
