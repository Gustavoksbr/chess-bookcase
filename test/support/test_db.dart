import 'dart:io';

import 'package:chess_bookcase/chess/openings.dart';
import 'package:chess_bookcase/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Banco SQLite de verdade (em arquivo temporário) para testar os fluxos do app.
Future<void> setUpTestDb() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final dir = await Directory.systemTemp.createTemp('rookcase_test_');
  await databaseFactory.setDatabasesPath(dir.path);
  SharedPreferences.setMockInitialValues({});
  await AppSettings.instance.load();
  Openings.instance.loadFromText(File('assets/openings.tsv').readAsStringSync());
}
