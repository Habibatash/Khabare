// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'services/app_backend.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final preferences = await SharedPreferences.getInstance();
  final backend = await KhabareBackend.initialize();
  final state = AppState(backend, preferences);
  await state.restore();
  await state.initializeDeviceSecurity();
  runApp(KhabareApp(state: state));
}
