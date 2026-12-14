import 'package:flutter_test/flutter_test.dart';
import 'package:khabare/config/app_config.dart';

void main() {
  test('Khabare app configuration is set', () {
    expect(AppConfig.appName, 'خبرې');
    expect(AppConfig.packageName, 'khabare');
    expect(AppConfig.applicationId, 'com.khabare.app');
    expect(AppConfig.supabaseUrl, startsWith('https://'));
    expect(AppConfig.cloudinaryUploadEndpoint, contains('tqs5445l'));
  });
}
