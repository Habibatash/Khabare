import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'services/app_backend.dart';
import 'services/auth_validation.dart';
import 'services/chat_service.dart';
import 'services/channel_service.dart';
import 'services/contact_discovery.dart';
import 'services/community_service.dart';
import 'services/device_security.dart';
import 'services/secure_chat_lock.dart';
import 'services/push_notifications.dart';

const waGreen = Color(0xFF008069);
const waBright = Color(0xFF25D366);
const darkBg = Color(0xFF070D10);
const darkSurface = Color(0xFF121B1F);
const darkOutgoing = Color(0xFF005C4B);
const lightWall = Color(0xFFEFEAE2);
const lightOutgoing = Color(0xFFD9FDD3);

String tr(BuildContext context, String ps, String en) =>
    AppStateScope.of(context).language == 'ps' ? ps : en;

class AppState extends ChangeNotifier {
  AppState(this.backend, this.preferences) {
    darkMode = preferences.getBool('dark_mode') ?? true;
    language = preferences.getString('language') ?? 'ps';
    wallpaper = preferences.getString('wallpaper') ?? 'default';
  }

  final KhabareBackend backend;
  final SharedPreferences preferences;
  final DeviceSecurityService deviceSecurity = DeviceSecurityService();
  final SecureChatLockService secureChatLock = SecureChatLockService();
  final PushNotificationService pushNotifications = PushNotificationService();
  User? user;
  Map<String, dynamic> profile = {};
  bool demoMode = false;
  bool profileReady = false;
  bool darkMode = false;
  String language = 'ps';
  String wallpaper = 'default';
  String pendingPhone = '';
  bool appLockEnabled = false;
  bool appLocked = false;
  bool _unlockInProgress = false;

  SupabaseClient? get client => backend.client;

  Future<void> initializeDeviceSecurity() async {
    appLockEnabled = preferences.getBool('app_lock_enabled') ?? false;
    appLocked = appLockEnabled;
  }

  Future<bool> configureAppLock(bool enabled) async {
    if (enabled) {
      final reason = language == 'ps'
          ? 'د خبرو د اپ د قلف فعالولو لپاره هویت تایید کړئ'
          : 'Authenticate to enable the Khabare app lock';
      final authenticated =
          await deviceSecurity.authenticate(localizedReason: reason);
      if (!authenticated) return false;
      appLockEnabled = true;
      appLocked = false;
    } else {
      appLockEnabled = false;
      appLocked = false;
    }
    await preferences.setBool('app_lock_enabled', appLockEnabled);
    notifyListeners();
    return true;
  }

  void lockForBackground() {
    if (appLockEnabled && !appLocked) {
      appLocked = true;
      notifyListeners();
    }
  }

  Future<bool> unlockApp() async {
    if (!appLockEnabled || !appLocked) return true;
    if (_unlockInProgress) return false;
    _unlockInProgress = true;
    try {
      final reason = language == 'ps'
          ? 'د خبرو د خلاصولو لپاره د ګوتې نښه، مخ یا د موبایل قلف تایید کړئ'
          : 'Unlock Khabare with biometrics or your device screen lock';
      final authenticated =
          await deviceSecurity.authenticate(localizedReason: reason);
      if (authenticated) {
        appLocked = false;
        notifyListeners();
      }
      return authenticated;
    } finally {
      _unlockInProgress = false;
    }
  }
  Future<Set<String>> getLockedChatIds() =>
      secureChatLock.getLockedChatIds(accountId: userId);

  Future<void> setChatLocked(String chatId, bool locked) =>
      secureChatLock.setLocked(chatId, locked, accountId: userId);

  Future<bool> authenticateForChatLock() {
    final reason = language == 'ps'
        ? 'د قلف شوو خبرو د خلاصولو لپاره هویت تایید کړئ'
        : 'Authenticate to open your locked chats';
    return deviceSecurity.authenticate(localizedReason: reason);
  }

  String get userId => demoMode ? 'demo-user' : (user?.id ?? '');

  Future<void> restore() async {
    user = backend.currentUser;
    if (user != null && client != null) {
      try {
        final row = await client!.from('profiles').select().eq('id', user!.id).maybeSingle();
        if (row != null) {
          profile = Map<String, dynamic>.from(row);
          // Repair legacy email-auth profiles whose phone was saved as ''.
          profileReady = (row['phone'] ?? '').toString().trim().isNotEmpty;
        }
      } catch (_) {
        profileReady = false;
      }
    }
    if (user != null && client != null) {
      unawaited(updatePresence(true));
      // FCM is optional until the owner configures Firebase and migration 006.
      unawaited(pushNotifications.initializeAndRegister(client!));
    }
    notifyListeners();
  }

  void enterDemo() {
    demoMode = true;
    profileReady = true;
    profile = {
      'id': 'demo-user',
      'name': language == 'ps' ? 'کارن' : 'You',
      'about': 'Available',
      'phone': '+93 700 000 000',
    };
    notifyListeners();
  }

  Future<void> saveProfile({required String name, required String about, String? avatarUrl}) async {
    final current = user;
    if (demoMode || current == null || client == null) {
      profile = {
        'id': userId,
        'name': name,
        'about': about,
        if (avatarUrl != null) 'avatar_url': avatarUrl,
      };
      profileReady = true;
      notifyListeners();
      return;
    }
    final authPhone = (current.phone ?? '').trim();
    final pending = pendingPhone.trim();
    final profilePhone = (profile['phone'] ?? '').toString().trim();
    final metadataPhone = (current.userMetadata?['phone'] ?? '').toString().trim();
    // Supabase can return an empty string (not null) for email-auth users.
    final savedPhone = authPhone.isNotEmpty
        ? authPhone
        : pending.isNotEmpty
            ? pending
            : profilePhone.isNotEmpty
                ? profilePhone
                : metadataPhone;

    if (savedPhone.isEmpty) {
      throw StateError('د موبایل شمېره نشته. بېرته لاړ شئ او شمېره ولیکئ.');
    }

    final phoneOwner = await client!
        .from('profiles')
        .select('id')
        .eq('phone', savedPhone)
        .neq('id', current.id)
        .maybeSingle();
    if (phoneOwner != null) {
      throw StateError('دا موبایل شمېره له بل حساب سره ثبت ده.');
    }

    final data = <String, dynamic>{
      'id': current.id,
      'phone': savedPhone,
      'name': name,
      'about': about,
      'avatar_url': avatarUrl ?? profile['avatar_url'],
      'is_online': true,
      'last_seen': DateTime.now().toUtc().toIso8601String(),
    };
    // The authenticated user ID is the profile identity, not the phone.
    await client!.from('profiles').upsert(data, onConflict: 'id');
    profile = data;
    profileReady = true;
    notifyListeners();
  }

  Future<void> setLanguage(String value) async {
    language = value;
    await preferences.setString('language', value);
    notifyListeners();
  }

  Future<void> setDarkMode(bool value) async {
    darkMode = value;
    await preferences.setBool('dark_mode', value);
    notifyListeners();
  }

  Future<void> setWallpaper(String value) async {
    wallpaper = value;
    await preferences.setString('wallpaper', value);
    notifyListeners();
  }

  Future<void> updatePresence(bool online) async {
    if (demoMode || client == null || user == null) return;
    try {
      await client!.rpc('set_my_presence', params: {'p_is_online': online});
    } catch (_) {
      // Presence is best-effort; a network interruption must not block app use.
    }
  }

  Future<void> signOut() async {
    await updatePresence(false);
    if (!demoMode && client != null) {
      await pushNotifications.unregisterCurrentDevice(client!);
      await client!.auth.signOut();
    }
    user = null;
    profile = {};
    profileReady = false;
    demoMode = false;
    notifyListeners();
  }
}

class KhabareApp extends StatelessWidget {
  const KhabareApp({super.key, required this.state});
  final AppState state;

  ThemeData _theme(bool dark) {
    return ThemeData(
      useMaterial3: true,
      brightness: dark ? Brightness.dark : Brightness.light,
      colorScheme: ColorScheme.fromSeed(
        seedColor: waGreen,
        brightness: dark ? Brightness.dark : Brightness.light,
        primary: dark ? const Color(0xFF00A884) : waGreen,
        surface: dark ? darkSurface : Colors.white,
      ),
      scaffoldBackgroundColor: dark ? darkBg : Colors.white,
      appBarTheme: AppBarTheme(
        backgroundColor: dark ? const Color(0xFF070D0F) : waGreen,
        foregroundColor: Colors.white,
        elevation: 0,
        titleTextStyle: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: Colors.white),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: dark ? darkSurface : Colors.white,
        indicatorColor: dark ? darkOutgoing : lightOutgoing,
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: Color(0xFF00A884),
        foregroundColor: Colors.white,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? darkSurface : const Color(0xFFF5F7F8),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: dark ? const Color(0xFF29343A) : const Color(0xFF263238),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppStateScope(
      state: state,
      child: AnimatedBuilder(
        animation: state,
        builder: (context, _) => MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'خبرې',
          theme: _theme(false),
          darkTheme: _theme(true),
          themeMode: state.darkMode ? ThemeMode.dark : ThemeMode.light,
          builder: (context, child) => Directionality(
            textDirection: state.language == 'ps' ? TextDirection.rtl : TextDirection.ltr,
            child: AppLockGate(
              state: state,
              child: child ?? const SizedBox.shrink(),
            ),
          ),
          home: RootGate(state: state),
        ),
      ),
    );
  }
}


class AppLockGate extends StatefulWidget {
  const AppLockGate({super.key, required this.state, required this.child});
  final AppState state;
  final Widget child;

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.state.appLocked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(widget.state.unlockApp());
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycleState) {
    if (lifecycleState == AppLifecycleState.paused ||
        lifecycleState == AppLifecycleState.detached) {
      widget.state.lockForBackground();
      unawaited(widget.state.updatePresence(false));
    } else if (lifecycleState == AppLifecycleState.resumed) {
      unawaited(widget.state.updatePresence(true));
      if (widget.state.appLocked) unawaited(widget.state.unlockApp());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.state,
      builder: (context, _) => Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (widget.state.appLocked)
            Positioned.fill(
              child: _AppLockScreen(onUnlock: widget.state.unlockApp),
            ),
        ],
      ),
    );
  }
}

class _AppLockScreen extends StatelessWidget {
  const _AppLockScreen({required this.onUnlock});
  final Future<bool> Function() onUnlock;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: darkBg,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(28),
                  child: Image.asset(
                    'assets/icon/app_icon.png',
                    width: 104,
                    height: 104,
                  ),
                ),
                const SizedBox(height: 28),
                const Icon(Icons.fingerprint, color: waBright, size: 54),
                const SizedBox(height: 18),
                Text(
                  tr(context, 'خبرې خوندي دی', 'Khabare is locked'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 23,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  tr(
                    context,
                    'د ګوتې نښه، د مخ پېژندنه یا د موبایل د سکرین قلف وکاروئ.',
                    'Use your fingerprint, face, or device screen lock to continue.',
                  ),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, height: 1.5),
                ),
                const SizedBox(height: 28),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () => unawaited(onUnlock()),
                    icon: const Icon(Icons.lock_open),
                    label: Text(tr(context, 'خلاصول', 'Unlock')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AppStateScope extends InheritedWidget {
  const AppStateScope({super.key, required this.state, required super.child});
  final AppState state;

  static AppState of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppStateScope>();
    assert(scope != null, 'AppStateScope not found');
    return scope!.state;
  }

  @override
  bool updateShouldNotify(AppStateScope oldWidget) => oldWidget.state != state;
}

class RootGate extends StatefulWidget {
  const RootGate({super.key, required this.state});
  final AppState state;

  @override
  State<RootGate> createState() => _RootGateState();
}

class _RootGateState extends State<RootGate> {
  bool loading = true;
  late final VoidCallback listener;

  @override
  void initState() {
    super.initState();
    listener = () { if (mounted) setState(() {}); };
    widget.state.addListener(listener);
    _start();
  }

  Future<void> _start() async {
    await Future<void>.delayed(const Duration(milliseconds: 900));
    await widget.state.restore();
    if (mounted) setState(() => loading = false);
  }

  @override
  void dispose() {
    widget.state.removeListener(listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const SplashScreen();
    if (widget.state.profileReady) return HomeShell(state: widget.state);
    return WelcomeScreen(state: widget.state);
  }
}

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.white,
    body: Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: Image.asset('assets/icon/app_icon.png', width: 118, height: 118),
        ),
        const SizedBox(height: 16),
        const Text('خبرې', style: TextStyle(color: waGreen, fontSize: 28, fontWeight: FontWeight.w800)),
      ]),
    ),
  );
}

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(26),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(34),
              child: Image.asset('assets/icon/app_icon.png', width: 180, height: 180),
            ),
            const SizedBox(height: 28),
            Text(tr(context, 'خبرې ته ښه راغلاست', 'Welcome to Khabare'),
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800), textAlign: TextAlign.center),
            const SizedBox(height: 12),
            Text(tr(context, 'له خپلو ملګرو او کورنۍ سره په ساده او چټک ډول اړیکه ونیسئ.', 'Connect with friends and family in one simple place.'),
              textAlign: TextAlign.center, style: TextStyle(height: 1.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 30),
            SizedBox(width: double.infinity, child: FilledButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PhoneEntryScreen(state: state))),
              child: Text(tr(context, 'منم او دوام ورکوم', 'Agree and continue')),
            )),
            TextButton(onPressed: state.enterDemo, child: Text(tr(context, 'د ازموینې حالت', 'Try demo mode'))),
            const SizedBox(height: 14),
            Text(tr(context, 'د محرمیت تګلاره او د خدمتونو شرایط', 'Privacy Policy and Terms of Service'),
              style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ]),
        ),
      ),
    ),
  );
}

class PhoneEntryScreen extends StatefulWidget {
  const PhoneEntryScreen({super.key, required this.state});
  final AppState state;
  @override
  State<PhoneEntryScreen> createState() => _PhoneEntryScreenState();
}

class _PhoneEntryScreenState extends State<PhoneEntryScreen> {
  final number = TextEditingController();
  final email = TextEditingController();
  String prefix = '+93';
  bool busy = false;
  static const countryCodes = <String, String>{
    '🇦🇫 Afghanistan +93': '+93', '🇵🇰 Pakistan +92': '+92', '🇦🇪 UAE +971': '+971',
    '🇮🇷 Iran +98': '+98', '🇸🇦 Saudi Arabia +966': '+966', '🇹🇷 Türkiye +90': '+90',
    '🇬🇧 United Kingdom +44': '+44', '🇺🇸 United States +1': '+1',
  };

  void _message(String value) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));

  Future<void> _send() async {
    final digits = number.text.replaceAll(RegExp(r'\D'), '');
    final address = email.text.trim().toLowerCase();
    if (digits.length < 7 || digits.length > 12) {
      _message(tr(context, 'د موبایل سمه شمېره ولیکئ.', 'Enter a valid phone number.'));
      return;
    }
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(address)) {
      _message(tr(context, 'سم ایمیل ادرس ولیکئ.', 'Enter a valid email address.'));
      return;
    }
    if (widget.state.client == null) {
      _message(tr(context, 'له Supabase سره اړیکه نشته؛ انټرنېټ وګورئ.', 'Supabase is unavailable. Check your connection.'));
      return;
    }

    setState(() => busy = true);
    // Convert national numbers such as 0700... to E.164 (+93700...).
    final nationalDigits = digits.startsWith('0') ? digits.substring(1) : digits;
    final phone = '$prefix$nationalDigits';
    try {
      await widget.state.client!.auth.signInWithOtp(
        email: address,
        shouldCreateUser: true,
        data: {'phone': phone},
      );
      widget.state.pendingPhone = phone;
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => OtpScreen(
            state: widget.state,
            email: address,
            phone: phone,
          ),
        ),
      );
    } on AuthException catch (error) {
      _message(
        tr(context, 'د ایمیل کوډ ونه لېږل شو: ', 'Could not send email code: ') +
            error.message,
      );
    } catch (error) {
      _message(error.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    number.dispose();
    email.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr(context, 'ثبت نام یا ننوتل', 'Sign up or log in'))),
    body: Padding(
      padding: const EdgeInsets.all(22),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 14),
        Text(
          tr(context, 'د موبایل شمېره او ایمیل ولیکئ', 'Enter your phone number and email'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          tr(
            context,
            'د تایید کوډ به ستاسې ایمیل ته واستول شي؛ SMS ته اړتیا نشته.',
            'A verification code will be sent to your email. No SMS is required.',
          ),
          textAlign: TextAlign.center,
          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 24),
        DropdownButtonFormField<String>(
          initialValue: prefix,
          decoration: InputDecoration(labelText: tr(context, 'د هېواد کوډ', 'Country code')),
          items: countryCodes.entries
              .map((entry) => DropdownMenuItem(value: entry.value, child: Text(entry.key)))
              .toList(),
          onChanged: (value) => setState(() => prefix = value ?? '+93'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: number,
          keyboardType: TextInputType.phone,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
            labelText: tr(context, 'د موبایل شمېره', 'Phone number'),
            hintText: '700 123 456',
            prefixText: '$prefix  ',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: email,
          keyboardType: TextInputType.emailAddress,
          textDirection: TextDirection.ltr,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: tr(context, 'ایمیل ادرس', 'Email address'),
            hintText: 'name@example.com',
            prefixIcon: const Icon(Icons.email_outlined),
          ),
        ),
        const Spacer(),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: busy ? null : _send,
            child: busy
                ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(tr(context, 'د ایمیل کوډ ترلاسه کول', 'Send email code')),
          ),
        ),
        TextButton(
          onPressed: widget.state.enterDemo,
          child: Text(tr(context, 'د ازموینې حالت', 'Use demo mode')),
        ),
        Text(
          tr(
            context,
            'یادونه: د ایمیل تایید حساب ثابتوي؛ د موبایل د مالکیت SMS تایید نه کوي.',
            'Note: Email verification does not prove ownership of the phone number.',
          ),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ]),
    ),
  );
}

class OtpScreen extends StatefulWidget {
  const OtpScreen({
    super.key,
    required this.state,
    required this.email,
    required this.phone,
  });
  final AppState state;
  final String email;
  final String phone;
  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  final otp = TextEditingController();
  bool busy = false;
  int resendSeconds = 15;
  Timer? resendTimer;

  @override
  void initState() {
    super.initState();
    _startResendCountdown();
  }

  void _startResendCountdown() {
    resendTimer?.cancel();
    resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (resendSeconds <= 1) {
        setState(() => resendSeconds = 0);
        timer.cancel();
      } else {
        setState(() => resendSeconds--);
      }
    });
  }

  Future<void> _resendCode() async {
    if (busy || resendSeconds > 0) return;
    setState(() => busy = true);
    try {
      await widget.state.client!.auth.signInWithOtp(
        email: widget.email,
        shouldCreateUser: true,
        data: {'phone': widget.phone},
      );
      otp.clear();
      if (!mounted) return;
      setState(() => resendSeconds = 15);
      _startResendCountdown();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(context, 'نوی تایید کوډ ایمیل ته ولېږل شو.', 'A new verification code was sent.'),
          ),
        ),
      );
    } on AuthException catch (error) {
      final message = error.message.toLowerCase();
      final displayMessage =
          message.contains('rate') || message.contains('after') ||
                  message.contains('security') || message.contains('too many')
              ? tr(
                  context,
                  'د امنیت لپاره لږ انتظار وکړئ، بیا نوی کوډ وغواړئ.',
                  'Please wait before requesting another code.',
                )
              : error.message;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(displayMessage)),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString())),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _verify() async {
    final token = otp.text.trim();
    if (!isValidEmailOtp(token)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(context, 'بشپړ ۶ یا ۸ عددي کوډ ولیکئ.', 'Enter the complete 6- or 8-digit code.'),
          ),
        ),
      );
      return;
    }
    setState(() => busy = true);
    try {
      final response = await widget.state.client!.auth.verifyOTP(
        email: widget.email,
        token: token,
        type: OtpType.email,
      );
      widget.state.user = response.user;
      widget.state.pendingPhone = widget.phone;

      final currentUser = response.user;
      if (currentUser == null) {
        throw StateError('Verification succeeded but no user session was returned.');
      }

      final existingProfile = await widget.state.client!
          .from('profiles')
          .select('phone')
          .eq('id', currentUser.id)
          .maybeSingle();

      final existingPhone =
          (existingProfile?['phone'] ?? '').toString().trim();
      if (existingProfile != null &&
          existingPhone.isNotEmpty &&
          existingPhone != widget.phone) {
        await widget.state.client!.auth.signOut();
        widget.state.user = null;
        throw StateError(
          'This email is already registered with a different phone number.',
        );
      }

      await widget.state.restore();
      if (!mounted) return;
      if (widget.state.profileReady) {
        Navigator.popUntil(context, (route) => route.isFirst);
      } else {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => ProfileSetupScreen(state: widget.state),
          ),
        );
      }
    } on AuthException catch (error) {
      final message = error.message.toLowerCase();
      final displayMessage = message.contains('expired') || message.contains('invalid')
          ? tr(
              context,
              'کوډ ناسم یا زوړ دی. که نوی کوډ مو غوښتی وي، د وروستي ایمیل کوډ وکاروئ.',
              'The code is invalid or expired. If you requested a new code, use only the latest email.',
            )
          : message.contains('rate') || message.contains('after') ||
                  message.contains('security') || message.contains('too many')
              ? tr(
                  context,
                  'د کوډ د بیا غوښتلو لپاره لږ انتظار وکړئ.',
                  'Please wait before requesting another code.',
                )
              : error.message;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(displayMessage)));
    } catch (error) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    resendTimer?.cancel();
    otp.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr(context, 'د ایمیل کوډ تایید', 'Verify email code'))),
    body: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(children: [
        const SizedBox(height: 26),
        Text(widget.email, textDirection: TextDirection.ltr),
        const SizedBox(height: 8),
        Text(widget.phone, textDirection: TextDirection.ltr),
        const SizedBox(height: 20),
        Text(tr(context, 'د ایمیل ۶ یا ۸ عددي کوډ ولیکئ', 'Enter the 6- or 8-digit email code')),
        const SizedBox(height: 16),
        TextField(
          controller: otp,
          maxLength: 8,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          textAlign: TextAlign.center,
          textDirection: TextDirection.ltr,
          decoration: const InputDecoration(
            hintText: '00000000',
            helperText: '6 or 8 digits',
          ),
        ),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: busy ? null : _verify,
            child: busy
                ? const CircularProgressIndicator()
                : Text(tr(context, 'تایید او دوام', 'Verify and continue')),
          ),
        ),
        const SizedBox(height: 10),
        TextButton(
          onPressed: busy || resendSeconds > 0 ? null : _resendCode,
          child: Text(
            resendSeconds > 0
                ? tr(
                    context,
                    'کوډ بیا لېږل (${resendSeconds}s)',
                    'Resend code (${resendSeconds}s)',
                  )
                : tr(context, 'نوی کوډ وغواړئ', 'Resend a new code'),
          ),
        ),
      ]),
    ),
  );
}

class ProfileSetupScreen extends StatefulWidget {
  const ProfileSetupScreen({super.key, required this.state});
  final AppState state;
  @override
  State<ProfileSetupScreen> createState() => _ProfileSetupScreenState();
}

class _ProfileSetupScreenState extends State<ProfileSetupScreen> {
  final name = TextEditingController();
  final about = TextEditingController(text: 'Available');
  final picker = ImagePicker();
  String? avatarUrl;
  bool busy = false;
  bool uploading = false;

  Future<void> _pickAvatar() async {
    final file = await picker.pickImage(source: ImageSource.gallery, imageQuality: 85, maxWidth: 1400);
    if (file == null) return;
    setState(() => uploading = true);
    try {
      avatarUrl = await widget.state.backend.upload(File(file.path));
      if (mounted) setState(() {});
    } catch (error) {
      _notice('${tr(context, 'انځور پورته نه شو: ', 'Avatar upload failed: ')}$error');
    } finally { if (mounted) setState(() => uploading = false); }
  }

  Future<void> _save() async {
    if (name.text.trim().isEmpty) { _notice(tr(context, 'خپل نوم ولیکئ.', 'Enter your name.')); return; }
    setState(() => busy = true);
    try {
      await widget.state.saveProfile(name: name.text.trim(), about: about.text.trim().isEmpty ? 'Available' : about.text.trim(), avatarUrl: avatarUrl);
      if (mounted) Navigator.popUntil(context, (route) => route.isFirst);
    } catch (error) { _notice(error.toString()); }
    finally { if (mounted) setState(() => busy = false); }
  }

  void _notice(String value) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  @override
  void dispose() { name.dispose(); about.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr(context, 'د پروفایل معلومات', 'Profile info'))),
    body: Padding(padding: const EdgeInsets.all(22), child: Column(children: [
      const SizedBox(height: 20), InkWell(onTap: uploading ? null : _pickAvatar, child: CircleAvatar(radius: 55,
        backgroundColor: waBright, backgroundImage: avatarUrl == null ? null : NetworkImage(avatarUrl!),
        child: uploading ? const CircularProgressIndicator(color: Colors.white) : avatarUrl == null ? const Icon(Icons.add_a_photo, color: Colors.white, size: 38) : null)),
      const SizedBox(height: 12), Text(tr(context, 'د پروفایل انځور وټاکئ', 'Choose profile photo')),
      const SizedBox(height: 24), TextField(controller: name, maxLength: 25, decoration: InputDecoration(labelText: tr(context, 'ستاسو نوم', 'Your name'))),
      const SizedBox(height: 10), TextField(controller: about, maxLength: 40, decoration: InputDecoration(labelText: tr(context, 'ستاسو حال', 'About'))),
      const Spacer(), SizedBox(width: double.infinity, child: FilledButton(onPressed: busy ? null : _save,
        child: busy ? const CircularProgressIndicator() : Text(tr(context, 'بشپړ', 'Done')))),
    ])),
  );
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.state});
  final AppState state;
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int tab = 0;
  final search = TextEditingController();
  String query = '';
  late final ChatService chats;

  @override
  void initState() {
    super.initState();
    chats = ChatService(widget.state.backend, widget.state.userId, demo: widget.state.demoMode);
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> _quickCamera() async {
    if (tab == 0) setState(() => tab = 1);
    final image = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 85,
      maxWidth: 1400,
    );
    if (image == null) return;
    try {
      final url = await widget.state.backend.upload(File(image.path));
      await chats.createStatus(mediaUrl: url);
      if (!mounted) return;
      setState(() => tab = 1);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr(context, 'تازه خپور شو.', 'Update posted.'))),
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
    }
  }

  Future<void> _menuAction(String value) async {
    if (value == 'settings') {
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => SettingsScreen(state: widget.state),
      ));
    } else if (value == 'group' || value == 'broadcast') {
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => GroupComposerScreen(
          state: widget.state,
          service: chats,
          broadcast: value == 'broadcast',
        ),
      ));
    } else if (value == 'starred') {
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => StarredMessagesScreen(state: widget.state, service: chats),
      ));
    } else if (value == 'devices') {
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => const LinkedDevicesScreen(),
      ));
    } else if (value == 'logout') {
      await widget.state.signOut();
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final labels = [
      tr(context, 'چټونه', 'Chats'),
      tr(context, 'تازه', 'Updates'),
      tr(context, 'ټولنې', 'Communities'),
      tr(context, 'زنګونه', 'Calls'),
    ];
    return Scaffold(
      backgroundColor: dark ? const Color(0xFF070D0F) : Colors.white,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        titleSpacing: 18,
        title: const Text(
          'خبرې',
          style: TextStyle(fontSize: 25, fontWeight: FontWeight.w800, letterSpacing: .1),
        ),
        actions: [
          IconButton(
            tooltip: tr(context, 'کمره', 'Camera'),
            onPressed: _quickCamera,
            icon: const Icon(Icons.camera_alt_outlined),
          ),
          PopupMenuButton<String>(
            onSelected: _menuAction,
            itemBuilder: (context) => [
              PopupMenuItem(value: 'group', child: Text(tr(context, 'نوې ډله', 'New group'))),
              PopupMenuItem(value: 'broadcast', child: Text(tr(context, 'نوی بروډکاسټ', 'New broadcast'))),
              PopupMenuItem(value: 'devices', child: Text(tr(context, 'نښلول شوي وسایل', 'Linked devices'))),
              PopupMenuItem(value: 'starred', child: Text(tr(context, 'ستوري شوي پیغامونه', 'Starred messages'))),
              const PopupMenuDivider(),
              PopupMenuItem(value: 'settings', child: Text(tr(context, 'تنظیمات', 'Settings'))),
              PopupMenuItem(value: 'logout', child: Text(tr(context, 'له حسابه وتل', 'Log out'))),
            ],
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          if (tab == 0)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 16, 10),
              child: Container(
                height: 46,
                decoration: BoxDecoration(
                  color: dark ? const Color(0xFF20282B) : const Color(0xFFF0F2F3),
                  borderRadius: BorderRadius.circular(28),
                ),
                child: TextField(
                  controller: search,
                  onChanged: (value) => setState(() => query = value),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: tr(context, 'لټون...', 'Search...'),
                    prefixIcon: const Icon(Icons.search_rounded, size: 22),
                    suffixIcon: query.isEmpty
                        ? null
                        : IconButton(
                            onPressed: () {
                              search.clear();
                              setState(() => query = '');
                            },
                            icon: const Icon(Icons.close, size: 18),
                          ),
                    filled: false,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
            ),
          Expanded(
            child: IndexedStack(
              index: tab,
              children: [
                ChatsTab(state: widget.state, service: chats, query: query),
                UpdatesTab(state: widget.state, service: chats),
                CommunitiesTab(state: widget.state, service: chats),
                CallsTab(state: widget.state),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          height: 68,
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 7, vertical: 5),
          decoration: BoxDecoration(
            color: dark ? const Color(0xFF071012) : Colors.white,
            border: Border(top: BorderSide(color: dark ? Colors.white10 : Colors.black12)),
          ),
          child: Row(
            children: List.generate(4, (index) {
              final icons = [
                (Icons.chat_bubble_outline_rounded, Icons.chat_bubble_rounded),
                (Icons.circle_outlined, Icons.circle),
                (Icons.groups_2_outlined, Icons.groups_2_rounded),
                (Icons.call_outlined, Icons.call_rounded),
              ];
              final selected = tab == index;
              return Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => setState(() => tab = index),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: 64,
                        height: 31,
                        decoration: BoxDecoration(
                          color: selected
                              ? (dark ? const Color(0xFF123D32) : const Color(0xFFD8F5E9))
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(22),
                        ),
                        child: Icon(
                          selected ? icons[index].$2 : icons[index].$1,
                          size: 21,
                          color: selected
                              ? (dark ? waBright : waGreen)
                              : (dark ? Colors.white70 : Colors.black54),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        labels[index],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected
                              ? (dark ? waBright : waGreen)
                              : (dark ? Colors.white70 : Colors.black54),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ),
        ),
      ),
      floatingActionButton: tab == 0
          ? FloatingActionButton(
              backgroundColor: waBright,
              foregroundColor: const Color(0xFF07110E),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => NewChatScreen(state: widget.state, service: chats),
                ),
              ),
              child: const Icon(Icons.add_comment_rounded),
            )
          : null,
    );
  }
}

class ChatsTab extends StatefulWidget {
  const ChatsTab({super.key, required this.state, required this.service, required this.query});
  final AppState state;
  final ChatService service;
  final String query;
  @override
  State<ChatsTab> createState() => _ChatsTabState();
}

class _ChatsTabState extends State<ChatsTab> {
  String filter = 'all';
  late Future<List<Map<String, dynamic>>> future;
  Set<String> lockedIds = <String>{};
  bool lockedIdsLoading = true;

  @override
  void initState() {
    super.initState();
    future = widget.service.listChats();
    _loadLockedIds();
  }

  Future<void> _loadLockedIds() async {
    try {
      final ids = await widget.state.getLockedChatIds();
      if (!mounted) return;
      setState(() {
        lockedIds = ids;
        lockedIdsLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => lockedIdsLoading = false);
      _notice('${tr(context, 'د قلف شوو چټونو لوستل ناکام شول: ', 'Could not read locked chats: ')}$error');
    }
  }

  void reload() {
    setState(() => future = widget.service.listChats());
    _loadLockedIds();
  }

  Future<void> _open(Map<String, dynamic> chat) async {
    final id = chat['id'].toString();
    if (lockedIds.contains(id)) {
      final authenticated = await widget.state.authenticateForChatLock();
      if (!authenticated || !mounted) return;
    }
    try { await widget.service.markRead(id); } catch (_) {}
    if (!mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(state: widget.state, chat: chat)));
    reload();
  }

  Future<void> _menu(Map<String, dynamic> chat) async {
    final action = await showModalBottomSheet<String>(context: context, showDragHandle: true, builder: (context) => SafeArea(child: Wrap(children: [
      _sheetAction(context, Icons.push_pin, tr(context, 'پین کول / لرې کول', 'Pin / unpin'), 'pin'),
      _sheetAction(context, Icons.archive, tr(context, 'ارشیف ته لېږل / ایستل', 'Archive / unarchive'), 'archive'),
      _sheetAction(context, Icons.volume_off, tr(context, 'خبرتیاوې غلې / فعالول', 'Mute / unmute'), 'mute'),
      _sheetAction(context, Icons.mark_chat_unread, tr(context, 'نالوستی / لوستل شوی', 'Toggle unread'), 'unread'),
      _sheetAction(context, Icons.lock_outline, tr(context, 'چټ قلف کول', 'Lock chat'), 'lock'),
      _sheetAction(context, Icons.delete_outline, tr(context, 'چټ ړنګول', 'Delete chat'), 'delete'),
    ])));
    if (action == null) return;
    final id = chat['id'].toString();
    try {
      if (action == 'pin') await widget.service.updateMembership(id, 'is_pinned', chat['is_pinned'] != true);
      if (action == 'archive') await widget.service.updateMembership(id, 'is_archived', chat['is_archived'] != true);
      if (action == 'mute') await widget.service.updateMembership(id, 'is_muted', chat['is_muted'] != true);
      if (action == 'lock') {
        final authenticated = await widget.state.deviceSecurity.authenticate(
          localizedReason: tr(
            context,
            'د دې چټ د قلفولو لپاره هویت تایید کړئ',
            'Authenticate to lock this chat',
          ),
        );
        if (!authenticated) return;
        await widget.state.setChatLocked(id, true);
        await _loadLockedIds();
      }
      if (action == 'delete') await widget.service.removeChatForMe(id);
      if (action == 'unread') {
        final next = (chat['unread'] as int? ?? 0) > 0 ? 0 : 1;
        await widget.state.preferences.setInt('unread_$id', next);
      }
      reload();
    } catch (error) { _notice(error.toString()); }
  }

  void _notice(String value) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, dynamic>>>(
    future: future,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) return const Center(child: CircularProgressIndicator());
      if (snapshot.hasError) return _ErrorView(message: snapshot.error.toString(), onRetry: reload);
      final rows = snapshot.data ?? [];
      if (lockedIdsLoading) return const Center(child: CircularProgressIndicator());
      final archivedRows = rows.where((chat) =>
          chat['is_archived'] == true && !lockedIds.contains(chat['id'].toString())).toList();
      final visible = rows.where((chat) {
        if (lockedIds.contains(chat['id'].toString())) return false;
        final archived = chat['is_archived'] == true;
        final isGroup = chat['is_group'] == true;
        final unread = (chat['unread'] as int? ?? 0) > 0 || (widget.state.preferences.getInt('unread_${chat['id']}') ?? 0) > 0;
        final pinned = chat['is_pinned'] == true;
        final name = (chat['name'] ?? '').toString().toLowerCase();
        final matches = switch (filter) {
          'unread' => !archived && unread,
          'favorites' => !archived && pinned,
          'groups' => !archived && isGroup,
          'archived' => archived,
          _ => !archived,
        };
        return matches && name.contains(widget.query.toLowerCase());
      }).toList()..sort((a, b) => (b['is_pinned'] == true ? 1 : 0).compareTo(a['is_pinned'] == true ? 1 : 0));
      return Column(children: [
        SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8), child: Row(children: [
          _Chip(label: tr(context, 'ټول', 'All'), value: 'all', selected: filter, onTap: _setFilter),
          _Chip(label: tr(context, 'نالوستي', 'Unread'), value: 'unread', selected: filter, onTap: _setFilter),
          _Chip(label: tr(context, 'غوره', 'Favorites'), value: 'favorites', selected: filter, onTap: _setFilter),
          _Chip(label: tr(context, 'ډلې', 'Groups'), value: 'groups', selected: filter, onTap: _setFilter),
        ])),
        if (filter == 'all' && lockedIds.isNotEmpty)
          ListTile(
            dense: true,
            leading: const Icon(Icons.lock_outline, color: waBright),
            title: Text(tr(context, 'قلف شوي چټونه', 'Locked chats')),
            subtitle: Text('${lockedIds.length}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              await Navigator.push(context, MaterialPageRoute(
                builder: (_) => LockedChatsScreen(state: widget.state, service: widget.service),
              ));
              reload();
            },
          ),
        if (filter == 'all' && archivedRows.isNotEmpty)
          ListTile(
            dense: true,
            leading: const Icon(Icons.archive_outlined),
            title: Text(tr(context, 'ارشیف شوي چټونه', 'Archived chats')),
            subtitle: Text('${archivedRows.length}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _setFilter('archived'),
          ),
        Expanded(child: RefreshIndicator(onRefresh: () async => reload(), child: visible.isEmpty
          ? ListView(children: [const SizedBox(height: 110), const Icon(Icons.chat_bubble_outline, size: 48), const SizedBox(height: 12), Center(child: Text(tr(context, 'دلته لا کوم چټ نشته.', 'No chats here yet.')))])
          : ListView.separated(itemCount: visible.length, separatorBuilder: (_, __) => const Divider(height: 1, indent: 76), itemBuilder: (context, index) {
              final chat = visible[index];
              final unread = (chat['unread'] as int? ?? 0) + (widget.state.preferences.getInt('unread_${chat['id']}') ?? 0);
              return ListTile(
                onTap: () => _open(chat), onLongPress: () => _menu(chat),
                leading: _Avatar(name: (chat['name'] ?? '?').toString(), url: chat['avatar_url']?.toString()),
                title: Row(children: [Expanded(child: Text((chat['name'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))), if (chat['is_pinned'] == true) const Icon(Icons.push_pin, size: 15)]),
                subtitle: Row(
                  children: [
                    if (chat['last_sender_id']?.toString() == widget.state.userId &&
                        chat['last_status'] != null) ...[
                      Icon(
                        Icons.done_all_rounded,
                        size: 15,
                        color: chat['last_status'] == 'read'
                            ? const Color(0xFF53BDEB)
                            : (Theme.of(context).brightness == Brightness.dark
                                ? Colors.white54
                                : Colors.black45),
                      ),
                      const SizedBox(width: 4),
                    ],
                    Expanded(
                      child: Text(
                        (chat['last_preview'] ?? '').toString(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(_time(chat['last_time']), style: const TextStyle(fontSize: 11)), const SizedBox(height: 4),
                  if (unread > 0) CircleAvatar(radius: 10, backgroundColor: waBright, child: Text('$unread', style: const TextStyle(fontSize: 11, color: Colors.white)))
                  else if (chat['is_muted'] == true) const Icon(Icons.volume_off, size: 16),
                ]),
              );
            }))),
      ]);
    },
  );

  void _setFilter(String value) => setState(() => filter = filter == value ? 'all' : value);
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.value, required this.selected, required this.onTap});
  final String label, value, selected;
  final ValueChanged<String> onTap;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final active = selected == value;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 7),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () => onTap(value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 7),
          decoration: BoxDecoration(
            color: active
                ? (dark ? const Color(0xFF143D32) : const Color(0xFFD9F5E9))
                : Colors.transparent,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: active
                  ? (dark ? const Color(0xFF236E57) : const Color(0xFF8BCBB1))
                  : (dark ? Colors.white24 : Colors.black26),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? (dark ? waBright : waGreen) : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.name, this.url, this.radius = 25});
  final String name;
  final String? url;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final cleanName = name.trim();
    final initial = cleanName.isEmpty ? '?' : String.fromCharCodes(cleanName.runes.take(1));
    return Stack(children: [
      CircleAvatar(radius: radius, backgroundColor: _avatarColor(name), backgroundImage: url == null || url!.isEmpty ? null : NetworkImage(url!),
        child: url == null || url!.isEmpty ? Text(initial, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 18)) : null),
    ]);
  }
}

Color _avatarColor(String value) {
  const colors = [Color(0xFF8067FF), Color(0xFF00A5F4), Color(0xFFE26AB6), Color(0xFFFA6533), Color(0xFF00A884), Color(0xFF64748B)];
  return colors[value.hashCode.abs() % colors.length];
}

Widget _sheetAction(BuildContext context, IconData icon, String title, String value) => ListTile(leading: Icon(icon), title: Text(title), onTap: () => Navigator.pop(context, value));
String _time(dynamic value) {
  if (value == null) return '';
  final date = DateTime.tryParse(value.toString())?.toLocal();
  if (date == null) return '';
  return '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
}

class NewChatScreen extends StatefulWidget {
  const NewChatScreen({super.key, required this.state, required this.service});
  final AppState state;
  final ChatService service;
  @override
  State<NewChatScreen> createState() => _NewChatScreenState();
}

class _NewChatScreenState extends State<NewChatScreen> {
  final query = TextEditingController();
  late Future<List<Map<String, dynamic>>> future;
  @override
  void initState() { super.initState(); future = widget.service.searchProfiles(''); }
  void _search(String value) => setState(() => future = widget.service.searchProfiles(value));
  Future<void> _open(Map<String, dynamic> person) async {
    try {
      final id = await widget.service.createDirectChat(person);
      if (!mounted) return;
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => ChatScreen(state: widget.state, chat: {
        'id': id, 'name': person['name'] ?? person['phone'] ?? 'Contact', 'is_group': false, 'avatar_url': person['avatar_url'],
      })));
    } catch (error) { _notice(error.toString()); }
  }
  void _notice(String value) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  @override
  void dispose() { query.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr(context, 'نوی چټ', 'New chat'))),
    body: Column(children: [
      Padding(padding: const EdgeInsets.all(12), child: TextField(controller: query, onChanged: _search,
        decoration: InputDecoration(hintText: tr(context, 'د نوم یا شمېره له مخې لټون', 'Search by name or phone'), prefixIcon: const Icon(Icons.search)))),
      ListTile(leading: const CircleAvatar(backgroundColor: waGreen, child: Icon(Icons.group_add, color: Colors.white)), title: Text(tr(context, 'نوې ډله', 'New group')),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => GroupComposerScreen(state: widget.state, service: widget.service, broadcast: false)))),
      ListTile(leading: const CircleAvatar(backgroundColor: waGreen, child: Icon(Icons.campaign, color: Colors.white)), title: Text(tr(context, 'نوی بروډکاسټ', 'New broadcast')),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => GroupComposerScreen(state: widget.state, service: widget.service, broadcast: true)))),
      ListTile(
        leading: const CircleAvatar(
          backgroundColor: Color(0xFF1D6B55),
          child: Icon(Icons.contacts_outlined, color: Colors.white),
        ),
        title: Text(tr(context, 'د موبایل له تماسونو ملګري پیدا کړئ', 'Find friends from contacts')),
        subtitle: Text(tr(context, 'د تماس نومونه یوازې په موبایل کې پاتې کېږي', 'Contact names stay on this device')),
        onTap: () => Navigator.push(context, MaterialPageRoute(
          builder: (_) => ContactsSyncScreen(
            state: widget.state,
            chatService: widget.service,
          ),
        )),
      ),
      ListTile(leading: const CircleAvatar(backgroundColor: waGreen, child: Icon(Icons.person_add, color: Colors.white)), title: Text(tr(context, 'نوی تماس', 'New contact')),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => NewContactScreen(service: widget.service)))),
      const Divider(height: 1),
      Expanded(child: FutureBuilder<List<Map<String, dynamic>>>(future: future, builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError) return Center(child: Text(tr(context, 'لټون ناکام شو.', 'Search failed.')));
        final people = snapshot.data ?? [];
        if (query.text.trim().length < 3) {
          return Center(child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              tr(context, 'د لټون لپاره لږ تر لږه ۳ توري یا د شمېرې ۳ عدد ولیکئ.', 'Type at least 3 characters or digits to search.'),
              textAlign: TextAlign.center,
            ),
          ));
        }
        if (people.isEmpty) {
          return Center(child: Text(tr(context, 'کاروونکی ونه موندل شو.', 'No users found.')));
        }
        return ListView.builder(itemCount: people.length, itemBuilder: (context, index) {
          final person = people[index];
          return ListTile(leading: _Avatar(name: (person['name'] ?? '?').toString(), url: person['avatar_url']?.toString()),
            title: Text((person['name'] ?? '').toString()), subtitle: Text((person['phone'] ?? '').toString()), onTap: () => _open(person));
        });
      })),
    ]),
  );
}

class ContactsSyncScreen extends StatefulWidget {
  const ContactsSyncScreen({
    super.key,
    required this.state,
    required this.chatService,
  });
  final AppState state;
  final ChatService chatService;

  @override
  State<ContactsSyncScreen> createState() => _ContactsSyncScreenState();
}

class _ContactsSyncScreenState extends State<ContactsSyncScreen> {
  late final ContactDiscoveryService discovery;
  List<ContactMatch> matches = const [];
  bool loading = false;
  int completedBatches = 0;
  int totalBatches = 0;
  String? error;

  @override
  void initState() {
    super.initState();
    discovery = ContactDiscoveryService(
      widget.state.backend,
      widget.state.userId,
      demo: widget.state.demoMode,
    );
  }

  Future<void> _sync() async {
    final allowed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr(context, 'د تماسونو محرمیت', 'Contacts privacy')),
        content: Text(
          tr(
            context,
            'د موبایل د تماسونو نومونه او ایمیلونه نه پورته کېږي. یوازې د شمېرې ارزښتونه د ثبت شوو خبرو حسابونو سره د موندلو لپاره Supabase ته استول کېږي. دا معلومات د تماسونو په لېست کې نه ساتل کېږي. اجازه ورکوئ؟',
            'Contact names and emails are not uploaded. Phone numbers are sent to Supabase only to match registered Khabare accounts. They are not saved as an address book. Continue?',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(tr(context, 'نه', 'Not now')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(tr(context, 'اجازه ورکوم', 'Continue')),
          ),
        ],
      ),
    );
    if (allowed != true || !mounted) return;

    setState(() {
      loading = true;
      error = null;
      matches = const [];
      completedBatches = 0;
      totalBatches = 0;
    });
    try {
      final result = await discovery.findRegisteredContacts(
        onProgress: (completed, total) {
          if (mounted) {
            setState(() {
              completedBatches = completed;
              totalBatches = total;
            });
          }
        },
      );
      if (!mounted) return;
      setState(() => matches = result);
    } catch (exception) {
      if (mounted) setState(() => error = exception.toString());
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _open(ContactMatch match) async {
    try {
      final id = await widget.chatService.createDirectChat({
        'id': match.id,
        'name': match.contactName,
        'phone': match.phone,
        'avatar_url': match.avatarUrl,
      });
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => ChatScreen(
          state: widget.state,
          chat: {
            'id': id,
            'name': match.contactName,
            'is_group': false,
            'avatar_url': match.avatarUrl,
          },
        ),
      ));
    } catch (exception) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(exception.toString())),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr(context, 'د موبایل تماسونه', 'Phone contacts'))),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            tr(
              context,
              'هغه خلک ومومئ چې په خبرو کې حساب لري. نومونه په موبایل کې پاتې کېږي.',
              'Find people who already use Khabare. Contact names stay on your phone.',
            ),
            textAlign: TextAlign.center,
            style: TextStyle(
              height: 1.5,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: loading ? null : _sync,
              icon: loading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.sync_rounded),
              label: Text(
                loading
                    ? tr(
                        context,
                        'تماسونه لټول کېږي ($completedBatches/$totalBatches)',
                        'Matching contacts ($completedBatches/$totalBatches)',
                      )
                    : tr(context, 'تماسونه همغږي کول', 'Find Khabare users'),
              ),
            ),
          ),
        ),
        if (loading) const LinearProgressIndicator(),
        if (error != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              error!,
              style: const TextStyle(color: Colors.redAccent),
              textAlign: TextAlign.center,
            ),
          ),
        if (!loading && matches.isNotEmpty)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 18, 16, 6),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                tr(context, 'په خبرو کې ثبت شوي تماسونه', 'Contacts on Khabare'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        Expanded(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : matches.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          error == null
                              ? tr(
                                  context,
                                  'د موندلو لپاره د تماسونو د همغږي تڼۍ کېکاږئ.',
                                  'Tap Find Khabare users to match your contacts.',
                                )
                              : tr(
                                  context,
                                  'تماسونه ونه موندل شول. اجازه او انټرنېټ وګورئ.',
                                  'Contacts could not be matched. Check permission and internet.',
                                ),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  : ListView.separated(
                      itemCount: matches.length,
                      separatorBuilder: (_, __) => const Divider(height: 1, indent: 76),
                      itemBuilder: (context, index) {
                        final match = matches[index];
                        return ListTile(
                          leading: _Avatar(
                            name: match.contactName,
                            url: match.avatarUrl,
                          ),
                          title: Text(match.contactName),
                          subtitle: Text(
                            '${match.profileName} • ${match.phone}',
                            textDirection: TextDirection.ltr,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: const Icon(Icons.chat_bubble_outline, color: waGreen),
                          onTap: () => _open(match),
                        );
                      },
                    ),
        ),
      ],
    ),
  );
}

class NewContactScreen extends StatefulWidget {
  const NewContactScreen({super.key, required this.service});
  final ChatService service;
  @override
  State<NewContactScreen> createState() => _NewContactScreenState();
}

class _NewContactScreenState extends State<NewContactScreen> {
  final phone = TextEditingController();
  @override
  void dispose() { phone.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr(context, 'نوی تماس', 'New contact'))),
    body: Padding(padding: const EdgeInsets.all(18), child: Column(children: [
      TextField(controller: phone, keyboardType: TextInputType.phone, textDirection: TextDirection.ltr,
        decoration: InputDecoration(labelText: tr(context, 'د موبایل شمېره', 'Phone number'), hintText: '+93 700 000 000')),
      const SizedBox(height: 14),
      SizedBox(width: double.infinity, child: FilledButton(onPressed: () async {
        try {
          final users = await widget.service.searchProfiles(phone.text.trim());
          if (!context.mounted) return;
          if (users.isEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(context, 'دا شمېره په خبرو کې ثبت شوې نه ده.', 'This number is not registered on Khabare.'))));
          } else {
            Navigator.pop(context);
          }
        } catch (error) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
        }
      }, child: Text(tr(context, 'لټون', 'Search')))),
    ])),
  );
}

class GroupComposerScreen extends StatefulWidget {
  const GroupComposerScreen({
    super.key,
    required this.state,
    required this.service,
    required this.broadcast,
    this.communityId,
  });
  final AppState state;
  final ChatService service;
  final bool broadcast;
  final String? communityId;
  @override
  State<GroupComposerScreen> createState() => _GroupComposerScreenState();
}

class _GroupComposerScreenState extends State<GroupComposerScreen> {
  final name = TextEditingController();
  final search = TextEditingController();
  final selected = <String>{};
  late Future<List<Map<String, dynamic>>> people;
  @override
  void initState() { super.initState(); people = widget.service.searchProfiles(''); }
  @override
  void dispose() { name.dispose(); search.dispose(); super.dispose(); }
  Future<void> _create() async {
    if (selected.isEmpty && widget.communityId == null) {
      _notice(tr(context, 'لږ تر لږه یو تماس وټاکئ.', 'Select at least one contact.'));
      return;
    }
    if (name.text.trim().isEmpty) {
      _notice(tr(context, 'نوم ولیکئ.', 'Enter a name.'));
      return;
    }
    try {
      if (widget.broadcast) {
        for (final id in selected) {
          final target = {'id': id, 'name': name.text.trim()};
          final chatId = await widget.service.createDirectChat(target);
          await widget.service.sendMessage(chatId: chatId, content: name.text.trim());
        }
      } else if (widget.communityId != null) {
        final communityService = CommunityService(
          widget.state.backend,
          widget.state.userId,
          demo: widget.state.demoMode,
        );
        await communityService.createCommunityGroup(
          communityId: widget.communityId!,
          title: name.text.trim(),
          memberIds: selected.toList(),
        );
      } else {
        await widget.service.createGroup(name.text.trim(), selected.toList());
      }
      if (!mounted) return;
      Navigator.pop(context);
    } catch (error) {
      _notice(error.toString());
    }
  }
  void _notice(String value) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(
      widget.broadcast
          ? tr(context, 'نوی بروډکاسټ', 'New broadcast')
          : widget.communityId != null
              ? tr(context, 'د ټولنې فرعي ډله', 'Community sub-group')
              : tr(context, 'نوې ډله', 'New group'),
    )),
    body: Column(children: [
      Padding(padding: const EdgeInsets.all(12), child: TextField(controller: name, decoration: InputDecoration(labelText: tr(context, 'د ډلې نوم', 'Group name')))),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: TextField(controller: search,
        onChanged: (value) => setState(() => people = widget.service.searchProfiles(value)),
        decoration: InputDecoration(hintText: tr(context, 'تماسونه ولټوئ', 'Search contacts'), prefixIcon: const Icon(Icons.search)))),
      Expanded(child: FutureBuilder<List<Map<String, dynamic>>>(future: people, builder: (context, snapshot) {
        final list = snapshot.data ?? [];
        return ListView.builder(itemCount: list.length, itemBuilder: (context, index) {
          final row = list[index]; final id = row['id'].toString();
          return CheckboxListTile(value: selected.contains(id), onChanged: (value) => setState(() { if (value == true) { selected.add(id); } else { selected.remove(id); } }),
            secondary: _Avatar(name: (row['name'] ?? '?').toString()), title: Text((row['name'] ?? '').toString()), subtitle: Text((row['phone'] ?? '').toString()));
        });
      })),
      SafeArea(child: Padding(padding: const EdgeInsets.all(12), child: SizedBox(width: double.infinity,
        child: FilledButton(onPressed: _create, child: Text(widget.broadcast ? tr(context, 'استول', 'Send') : tr(context, 'جوړول', 'Create')))))),
    ]),
  );
}

class LockedChatsScreen extends StatefulWidget {
  const LockedChatsScreen({super.key, required this.state, required this.service});
  final AppState state;
  final ChatService service;

  @override
  State<LockedChatsScreen> createState() => _LockedChatsScreenState();
}

class _LockedChatsScreenState extends State<LockedChatsScreen> {
  bool loading = true;
  List<Map<String, dynamic>> lockedChats = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ok = await widget.state.authenticateForChatLock();
    if (!ok || !mounted) {
      if (mounted) setState(() => loading = false);
      return;
    }
    try {
      final ids = await widget.state.getLockedChatIds();
      final chats = await widget.service.listChats();
      if (!mounted) return;
      setState(() {
        lockedChats = chats.where((chat) => ids.contains(chat['id'].toString())).toList();
        loading = false;
      });
    } catch (error) {
      if (mounted) setState(() => loading = false);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
    }
  }

  Future<void> _unlock(Map<String, dynamic> chat) async {
    final ok = await widget.state.authenticateForChatLock();
    if (!ok) return;
    await widget.state.setChatLocked(chat['id'].toString(), false);
    if (!mounted) return;
    setState(() => lockedChats.removeWhere((row) => row['id'] == chat['id']));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr(context, 'چټ له قلف څخه ووت.', 'Chat unlocked.'))),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr(context, 'قلف شوي چټونه', 'Locked chats'))),
    body: loading
        ? const Center(child: CircularProgressIndicator())
        : lockedChats.isEmpty
            ? Center(child: Text(tr(context, 'قلف شوي چټونه نشته.', 'No locked chats.')))
            : ListView.separated(
                itemCount: lockedChats.length,
                separatorBuilder: (_, __) => const Divider(height: 1, indent: 78),
                itemBuilder: (context, index) {
                  final chat = lockedChats[index];
                  return ListTile(
                    leading: _Avatar(
                      name: (chat['name'] ?? '?').toString(),
                      url: chat['avatar_url']?.toString(),
                    ),
                    title: Text((chat['name'] ?? '').toString()),
                    subtitle: Text(tr(context, 'د خلاصولو لپاره ټچ وکړئ', 'Tap to open securely')),
                    trailing: IconButton(
                      tooltip: tr(context, 'قلف لرې کول', 'Unlock chat'),
                      icon: const Icon(Icons.lock_open),
                      onPressed: () => _unlock(chat),
                    ),
                    onTap: () async {
                      final ok = await widget.state.authenticateForChatLock();
                      if (!ok || !mounted) return;
                      await Navigator.push(context, MaterialPageRoute(
                        builder: (_) => ChatScreen(state: widget.state, chat: chat),
                      ));
                    },
                    onLongPress: () => _unlock(chat),
                  );
                },
              ),
  );
}

class UpdatesTab extends StatefulWidget {
  const UpdatesTab({super.key, required this.state, required this.service});
  final AppState state;
  final ChatService service;
  @override
  State<UpdatesTab> createState() => _UpdatesTabState();
}

class _UpdatesTabState extends State<UpdatesTab> {
  late Future<List<Map<String, dynamic>>> future;
  @override
  void initState() { super.initState(); future = widget.service.statuses(); }
  void reload() => setState(() => future = widget.service.statuses());
  void _notice(String value) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));

  Future<void> _addText() async {
    final controller = TextEditingController();
    final text = await showDialog<String>(context: context, builder: (context) => AlertDialog(
      title: Text(tr(context, 'زما سټېټس', 'My status')),
      content: TextField(controller: controller, maxLength: 280, decoration: InputDecoration(hintText: tr(context, 'خپل سټېټس ولیکئ', 'Type a text status'))),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr(context, 'لغوه', 'Cancel'))),
        FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: Text(tr(context, 'خپرول', 'Post')))],
    ));
    controller.dispose();
    if (text == null || text.isEmpty) return;
    try { await widget.service.createStatus(content: text); reload(); } catch (error) { _notice(error.toString()); }
  }

  Future<void> _addImage() async {
    final image = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85, maxWidth: 1400);
    if (image == null) return;
    try { final url = await widget.state.backend.upload(File(image.path)); await widget.service.createStatus(mediaUrl: url); reload(); }
    catch (error) { _notice(error.toString()); }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, dynamic>>>(future: future, builder: (context, snapshot) {
    if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
    final statuses = snapshot.data ?? [];
    final avatarUrl = widget.state.profile['avatar_url']?.toString();
    return RefreshIndicator(onRefresh: () async => reload(), child: ListView(children: [
      ListTile(leading: Stack(children: [CircleAvatar(radius: 27, backgroundColor: waGreen, backgroundImage: avatarUrl == null || avatarUrl.isEmpty ? null : NetworkImage(avatarUrl), child: avatarUrl == null || avatarUrl.isEmpty ? const Icon(Icons.person, color: Colors.white) : null),
        const Positioned(right: 0, bottom: 0, child: CircleAvatar(radius: 10, backgroundColor: waBright, child: Icon(Icons.add, size: 15, color: Colors.white)))]),
        title: Text(tr(context, 'زما سټېټس', 'My status')), subtitle: Text(tr(context, 'د متن یا انځور سټېټس اضافه کړئ', 'Tap to add a text or photo status')),
        onTap: _addText, trailing: IconButton(onPressed: _addImage, icon: const Icon(Icons.photo_camera))),
      if (statuses.isNotEmpty) Padding(padding: const EdgeInsetsDirectional.fromSTEB(16, 18, 16, 8), child: Text(tr(context, 'وروستي تازه معلومات', 'Recent updates'), style: const TextStyle(fontWeight: FontWeight.w700))),
      ...statuses.map((row) => ListTile(
        leading: Container(padding: const EdgeInsets.all(3), decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: waBright, width: 2)), child: _Avatar(name: (row['name'] ?? 'K').toString(), url: row['avatar_url']?.toString())),
        title: Text((row['name'] ?? '').toString()), subtitle: Text((row['content'] ?? tr(context, 'انځور', 'Photo')).toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => StatusViewerScreen(status: row, statuses: statuses))),
      )),
      if (statuses.isEmpty) Padding(padding: const EdgeInsets.all(28), child: Text(tr(context, 'تر اوسه نوي سټېټسونه نشته.', 'No recent updates yet.'), textAlign: TextAlign.center)),
      const Divider(),
      ListTile(
        leading: const CircleAvatar(
          backgroundColor: Color(0xFF174F3E),
          child: Icon(Icons.campaign_outlined, color: Colors.white),
        ),
        title: Text(tr(context, 'چینلونه', 'Channels')),
        subtitle: Text(tr(context, 'چینلونه تعقیب او خپل چینل جوړ کړئ', 'Follow channels and create your own')),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(context, MaterialPageRoute(
          builder: (_) => ChannelsScreen(state: widget.state),
        )),
      ),
    ]));
  });
}

class StatusViewerScreen extends StatefulWidget {
  const StatusViewerScreen({
    super.key,
    required this.status,
    this.statuses = const [],
  });
  final Map<String, dynamic> status;
  final List<Map<String, dynamic>> statuses;

  @override
  State<StatusViewerScreen> createState() => _StatusViewerScreenState();
}

class _StatusViewerScreenState extends State<StatusViewerScreen> {
  static const _duration = Duration(seconds: 30);
  Timer? _timer;
  late List<Map<String, dynamic>> items;
  late int index;
  double progress = 0;

  Map<String, dynamic> get current => items[index];

  @override
  void initState() {
    super.initState();
    items = widget.statuses.isEmpty ? [widget.status] : widget.statuses;
    final wanted = widget.status['id']?.toString();
    final found = items.indexWhere((row) => row['id']?.toString() == wanted);
    index = found < 0 ? 0 : found;
    _startProgress();
  }

  void _startProgress() {
    _timer?.cancel();
    progress = 0;
    const tick = Duration(milliseconds: 100);
    _timer = Timer.periodic(tick, (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final next = progress + tick.inMilliseconds / _duration.inMilliseconds;
      if (next >= 1) {
        _next();
      } else {
        setState(() => progress = next);
      }
    });
  }

  void _next() {
    if (index >= items.length - 1) {
      _timer?.cancel();
      if (mounted) Navigator.pop(context);
      return;
    }
    setState(() => index++);
    _startProgress();
  }

  void _previous() {
    if (index == 0) {
      _startProgress();
      return;
    }
    setState(() => index--);
    _startProgress();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final row = current;
    final color = _parseColor(row['bg_color']?.toString());
    final media = row['media_url']?.toString() ?? '';
    final name = (row['name'] ?? tr(context, 'خبرې کاروونکی', 'Khabare user')).toString();
    final created = DateTime.tryParse((row['created_at'] ?? '').toString())?.toLocal();
    final time = created == null
        ? ''
        : '${created.hour.toString().padLeft(2, '0')}:${created.minute.toString().padLeft(2, '0')}';

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) {
            final width = MediaQuery.of(context).size.width;
            if (details.localPosition.dx < width / 3) {
              _previous();
            } else if (details.localPosition.dx > width * 2 / 3) {
              _next();
            } else {
              _timer?.cancel();
              Navigator.pop(context);
            }
          },
          onLongPressStart: (_) => _timer?.cancel(),
          onLongPressEnd: (_) => _startProgress(),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (media.isNotEmpty)
                Image.network(
                  media,
                  fit: BoxFit.contain,
                  loadingBuilder: (context, child, loading) =>
                      loading == null ? child : const Center(child: CircularProgressIndicator()),
                  errorBuilder: (_, __, ___) => Container(
                    color: darkSurface,
                    alignment: Alignment.center,
                    child: Text(tr(context, 'انځور نه شو پرانیستلای.', 'Could not load this status image.'), style: const TextStyle(color: Colors.white)),
                  ),
                )
              else
                Container(
                  color: color,
                  alignment: Alignment.center,
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    (row['content'] ?? '').toString(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 27,
                      height: 1.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              Positioned(
                top: 12,
                left: 12,
                right: 12,
                child: Row(
                  children: List.generate(items.length, (i) {
                    final value = i < index ? 1.0 : i == index ? progress : 0.0;
                    return Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(5),
                          child: LinearProgressIndicator(
                            value: value,
                            minHeight: 3,
                            color: Colors.white,
                            backgroundColor: Colors.white38,
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ),
              Positioned(
                top: 28,
                left: 12,
                right: 12,
                child: Row(
                  children: [
                    _Avatar(
                      name: name,
                      url: row['avatar_url']?.toString(),
                      radius: 17,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                          if (time.isNotEmpty)
                            Text(time, style: const TextStyle(color: Colors.white70, fontSize: 11)),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close, color: Colors.white),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ChannelsScreen extends StatefulWidget {
  const ChannelsScreen({super.key, required this.state});
  final AppState state;

  @override
  State<ChannelsScreen> createState() => _ChannelsScreenState();
}

class _ChannelsScreenState extends State<ChannelsScreen> {
  late final ChannelService service;
  late Future<List<Map<String, dynamic>>> future;

  @override
  void initState() {
    super.initState();
    service = ChannelService(
      widget.state.backend,
      widget.state.userId,
      demo: widget.state.demoMode,
    );
    future = service.listChannels();
  }

  void _reload() => setState(() => future = service.listChannels());

  Future<void> _createChannel() async {
    final title = TextEditingController();
    final description = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr(context, 'نوی چینل', 'Create a channel')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: title,
              maxLength: 80,
              decoration: InputDecoration(labelText: tr(context, 'د چینل نوم', 'Channel name')),
            ),
            TextField(
              controller: description,
              maxLength: 500,
              maxLines: 3,
              decoration: InputDecoration(labelText: tr(context, 'تشریح', 'Description')),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(tr(context, 'لغوه', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(tr(context, 'جوړول', 'Create')),
          ),
        ],
      ),
    );
    final name = title.text.trim();
    final about = description.text.trim();
    title.dispose();
    description.dispose();
    if (result != true || name.length < 2) return;

    try {
      final id = await service.createChannel(title: name, description: about);
      _reload();
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => ChannelDetailScreen(
          state: widget.state,
          service: service,
          channel: {
            'id': id,
            'owner_id': widget.state.userId,
            'title': name,
            'description': about,
            'is_owner': true,
            'is_following': true,
          },
        ),
      ));
      _reload();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(tr(context, 'چینلونه', 'Channels')),
      actions: [
        IconButton(
          tooltip: tr(context, 'چینل جوړول', 'Create channel'),
          onPressed: _createChannel,
          icon: const Icon(Icons.add),
        ),
      ],
    ),
    body: FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return _ErrorView(
            message: snapshot.error.toString(),
            onRetry: _reload,
          );
        }
        final channels = snapshot.data ?? [];
        if (channels.isEmpty) {
          return ListView(
            children: [
              const SizedBox(height: 80),
              const Icon(Icons.campaign_outlined, size: 58, color: waGreen),
              const SizedBox(height: 14),
              Center(
                child: Text(
                  tr(context, 'تر اوسه عام چینل نشته.', 'No public channels yet.'),
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),
              const SizedBox(height: 14),
              Center(
                child: FilledButton.icon(
                  onPressed: _createChannel,
                  icon: const Icon(Icons.add),
                  label: Text(tr(context, 'لومړی چینل جوړ کړئ', 'Create the first channel')),
                ),
              ),
            ],
          );
        }
        return RefreshIndicator(
          onRefresh: () async => _reload(),
          child: ListView.separated(
            itemCount: channels.length,
            separatorBuilder: (_, __) => const Divider(height: 1, indent: 78),
            itemBuilder: (context, index) {
              final channel = channels[index];
              return ListTile(
                leading: _Avatar(
                  name: (channel['title'] ?? '?').toString(),
                  url: channel['avatar_url']?.toString(),
                ),
                title: Text((channel['title'] ?? '').toString()),
                subtitle: Text(
                  (channel['description'] ?? '').toString().isEmpty
                      ? tr(context, 'چینل', 'Channel')
                      : (channel['description'] ?? '').toString(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: channel['is_following'] == true
                    ? const Icon(Icons.chevron_right)
                    : TextButton(
                        onPressed: () async {
                          try {
                            await service.follow(channel['id'].toString());
                            _reload();
                          } catch (error) {
                            if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(error.toString())),
                            );
                          }
                        },
                        child: Text(tr(context, 'تعقیبول', 'Follow')),
                      ),
                onTap: () async {
                  await Navigator.push(context, MaterialPageRoute(
                    builder: (_) => ChannelDetailScreen(
                      state: widget.state,
                      service: service,
                      channel: channel,
                    ),
                  ));
                  _reload();
                },
              );
            },
          ),
        );
      },
    ),
    floatingActionButton: FloatingActionButton(
      onPressed: _createChannel,
      backgroundColor: waBright,
      foregroundColor: const Color(0xFF07110E),
      child: const Icon(Icons.add),
    ),
  );
}

class ChannelDetailScreen extends StatefulWidget {
  const ChannelDetailScreen({
    super.key,
    required this.state,
    required this.service,
    required this.channel,
  });
  final AppState state;
  final ChannelService service;
  final Map<String, dynamic> channel;

  @override
  State<ChannelDetailScreen> createState() => _ChannelDetailScreenState();
}

class _ChannelDetailScreenState extends State<ChannelDetailScreen> {
  late Future<List<Map<String, dynamic>>> posts;
  bool following = false;
  bool owner = false;
  bool busy = false;
  final postText = TextEditingController();

  String get channelId => widget.channel['id'].toString();

  @override
  void initState() {
    super.initState();
    posts = widget.service.posts(channelId);
    following = widget.channel['is_following'] == true;
    owner = widget.channel['is_owner'] == true ||
        widget.channel['owner_id']?.toString() == widget.state.userId;
  }

  @override
  void dispose() {
    postText.dispose();
    super.dispose();
  }

  Future<void> _follow() async {
    setState(() => busy = true);
    try {
      if (following) {
        await widget.service.unfollow(channelId);
      } else {
        await widget.service.follow(channelId);
      }
      if (mounted) setState(() => following = !following);
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _publish({String? mediaUrl, String mediaType = 'text'}) async {
    final value = postText.text.trim();
    if (value.isEmpty && mediaUrl == null) return;
    setState(() => busy = true);
    try {
      await widget.service.publish(
        channelId: channelId,
        content: value,
        mediaUrl: mediaUrl,
        mediaType: mediaType,
      );
      postText.clear();
      if (mounted) setState(() => posts = widget.service.posts(channelId));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _pickPostImage() async {
    final image = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 85,
      maxWidth: 1600,
    );
    if (image == null) return;
    setState(() => busy = true);
    try {
      final url = await widget.state.backend.upload(File(image.path));
      await _publish(mediaUrl: url, mediaType: 'image');
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text((widget.channel['title'] ?? '').toString()),
      actions: [
        if (!owner)
          TextButton(
            onPressed: busy ? null : _follow,
            child: Text(
              following
                  ? tr(context, 'تعقیب پرېښودل', 'Unfollow')
                  : tr(context, 'تعقیبول', 'Follow'),
            ),
          ),
      ],
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              _Avatar(
                name: (widget.channel['title'] ?? '?').toString(),
                url: widget.channel['avatar_url']?.toString(),
                radius: 30,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (widget.channel['title'] ?? '').toString(),
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      (widget.channel['description'] ?? '').toString(),
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        if (owner)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                TextField(
                  controller: postText,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: 4000,
                  decoration: InputDecoration(
                    hintText: tr(context, 'د چینل تازه ولیکئ...', 'Write a channel update...'),
                  ),
                ),
                Row(
                  children: [
                    IconButton(
                      onPressed: busy ? null : _pickPostImage,
                      icon: const Icon(Icons.image_outlined),
                    ),
                    const Spacer(),
                    FilledButton.icon(
                      onPressed: busy ? null : () => _publish(),
                      icon: const Icon(Icons.send_rounded),
                      label: Text(tr(context, 'خپرول', 'Publish')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        Expanded(
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: posts,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text(snapshot.error.toString()));
              }
              final rows = snapshot.data ?? [];
              if (rows.isEmpty) {
                return Center(
                  child: Text(tr(context, 'تر اوسه کوم پوسټ نشته.', 'No posts yet.')),
                );
              }
              return RefreshIndicator(
                onRefresh: () async => setState(() => posts = widget.service.posts(channelId)),
                child: ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    final media = (row['media_url'] ?? '').toString();
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if ((row['content'] ?? '').toString().isNotEmpty)
                              Text((row['content'] ?? '').toString()),
                            if (media.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: Image.network(
                                  media,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => const SizedBox(
                                    height: 120,
                                    child: Center(child: Icon(Icons.broken_image_outlined)),
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 8),
                            Text(
                              _time(row['created_at']),
                              style: TextStyle(
                                fontSize: 11,
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ],
    ),
  );
}

class CommunitiesTab extends StatefulWidget {
  const CommunitiesTab({super.key, required this.state, required this.service});
  final AppState state;
  final ChatService service;
  @override
  State<CommunitiesTab> createState() => _CommunitiesTabState();
}

class _CommunitiesTabState extends State<CommunitiesTab> {
  late final CommunityService communities;
  late Future<List<Map<String, dynamic>>> future;

  @override
  void initState() {
    super.initState();
    communities = CommunityService(widget.state.backend, widget.state.userId, demo: widget.state.demoMode);
    future = communities.listCommunities();
  }

  void reload() => setState(() => future = communities.listCommunities());
  void _notice(String value) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));

  Future<void> _createCommunity() async {
    final title = TextEditingController();
    final description = TextEditingController();
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr(context, 'نوې ټولنه جوړول', 'Create a community')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: title, maxLength: 80, decoration: InputDecoration(labelText: tr(context, 'د ټولنې نوم', 'Community name'))),
            TextField(controller: description, maxLength: 500, maxLines: 3, decoration: InputDecoration(labelText: tr(context, 'تشریح', 'Description'))),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                tr(context, 'عامه ټولنه: نور کاروونکي ورګډېدای شي.', 'Public community: other users can join.'),
                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(tr(context, 'لغوه', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: Text(tr(context, 'جوړول', 'Create'))),
        ],
      ),
    );
    final name = title.text.trim();
    final about = description.text.trim();
    title.dispose();
    description.dispose();
    if (approved != true || name.length < 2) return;

    try {
      final id = await communities.createCommunity(title: name, description: about);
      reload();
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => CommunityDetailScreen(
          state: widget.state,
          chatService: widget.service,
          communityService: communities,
          community: {
            'id': id,
            'owner_id': widget.state.userId,
            'title': name,
            'description': about,
            'is_public': true,
            'is_member': true,
            'is_admin': true,
            'role': 'owner',
          },
        ),
      ));
      reload();
    } catch (error) {
      _notice(error.toString());
    }
  }

  Future<void> _open(Map<String, dynamic> community) async {
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => CommunityDetailScreen(
        state: widget.state,
        chatService: widget.service,
        communityService: communities,
        community: community,
      ),
    ));
    reload();
  }

  Future<void> _join(Map<String, dynamic> community) async {
    try {
      await communities.joinCommunity(community['id'].toString());
      reload();
      _notice(tr(context, 'تاسو له ټولنې سره یوځای شوئ.', 'You joined the community.'));
    } catch (error) {
      _notice(error.toString());
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, dynamic>>>(
    future: future,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot.hasError) {
        return _ErrorView(message: snapshot.error.toString(), onRetry: reload);
      }
      final rows = snapshot.data ?? [];
      final mine = rows.where((row) => row['is_member'] == true).toList();
      final discover = rows.where((row) => row['is_member'] != true).toList();
      return RefreshIndicator(
        onRefresh: () async => reload(),
        child: ListView(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 18, 16, 10),
              child: Row(
                children: [
                  Expanded(child: Text(tr(context, 'ستاسو ټولنې', 'Your communities'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
                  TextButton.icon(onPressed: _createCommunity, icon: const Icon(Icons.add, size: 18), label: Text(tr(context, 'جوړول', 'Create'))),
                ],
              ),
            ),
            if (mine.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 22),
                child: Column(
                  children: [
                    const Icon(Icons.groups_2_outlined, size: 48, color: waGreen),
                    const SizedBox(height: 12),
                    Text(
                      tr(context, 'ټولنه جوړه کړئ او خپلې ډلې په یوه ځای کې راټولې کړئ.', 'Create a community to bring related groups together.'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(onPressed: _createCommunity, icon: const Icon(Icons.add), label: Text(tr(context, 'نوې ټولنه', 'New community'))),
                  ],
                ),
              ),
            ...mine.map((community) => ListTile(
              leading: const CircleAvatar(backgroundColor: Color(0xFF174F3E), child: Icon(Icons.groups_2, color: Colors.white)),
              title: Text((community['title'] ?? '').toString()),
              subtitle: Text(
                (community['description'] ?? '').toString().isEmpty
                    ? tr(context, 'ټولنه او فرعي ډلې', 'Community and sub-groups')
                    : (community['description'] ?? '').toString(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(community),
            )),
            if (discover.isNotEmpty) ...[
              const Divider(height: 28),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
                child: Text(tr(context, 'عامې ټولنې', 'Discover communities'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
              ...discover.map((community) => ListTile(
                leading: const CircleAvatar(backgroundColor: waGreen, child: Icon(Icons.groups_outlined, color: Colors.white)),
                title: Text((community['title'] ?? '').toString()),
                subtitle: Text((community['description'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: TextButton(onPressed: () => _join(community), child: Text(tr(context, 'یوځای کېدل', 'Join'))),
                onTap: () => _join(community),
              )),
            ],
          ],
        ),
      );
    },
  );
}

class CommunityDetailScreen extends StatefulWidget {
  const CommunityDetailScreen({
    super.key,
    required this.state,
    required this.chatService,
    required this.communityService,
    required this.community,
  });
  final AppState state;
  final ChatService chatService;
  final CommunityService communityService;
  final Map<String, dynamic> community;

  @override
  State<CommunityDetailScreen> createState() => _CommunityDetailScreenState();
}

class _CommunityDetailScreenState extends State<CommunityDetailScreen> {
  late Future<List<Map<String, dynamic>>> groups;
  bool busy = false;

  String get communityId => widget.community['id'].toString();
  bool get isAdmin => widget.community['is_admin'] == true ||
      widget.community['owner_id']?.toString() == widget.state.userId;

  @override
  void initState() {
    super.initState();
    groups = widget.communityService.listGroups(communityId);
  }

  void _reload() => setState(() => groups = widget.communityService.listGroups(communityId));

  Future<void> _createGroup() async {
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => GroupComposerScreen(
        state: widget.state,
        service: widget.chatService,
        broadcast: false,
        communityId: communityId,
      ),
    ));
    _reload();
  }

  Future<void> _joinGroup(Map<String, dynamic> row) async {
    setState(() => busy = true);
    try {
      final chatId = await widget.communityService.joinCommunityGroup(
        communityId: communityId,
        chatId: row['chat_id'].toString(),
      );
      if (!mounted) return;
      _reload();
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => ChatScreen(state: widget.state, chat: {
          'id': chatId,
          'name': row['title'] ?? 'Group',
          'is_group': true,
        }),
      ));
      _reload();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _leaveCommunity() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr(context, 'له ټولنې وتل؟', 'Leave community?')),
        content: Text(tr(context, 'تاسو به د دې ټولنې غړی پاتې نه شئ.', 'You will no longer be a member of this community.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(tr(context, 'لغوه', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: Text(tr(context, 'وتل', 'Leave'))),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.communityService.leaveCommunity(communityId);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text((widget.community['title'] ?? '').toString()),
      actions: [
        if (!isAdmin && widget.community['is_member'] == true)
          IconButton(onPressed: _leaveCommunity, icon: const Icon(Icons.logout_rounded)),
      ],
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              const CircleAvatar(radius: 29, backgroundColor: Color(0xFF174F3E), child: Icon(Icons.groups_2_rounded, color: Colors.white, size: 27)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text((widget.community['title'] ?? '').toString(), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    Text((widget.community['description'] ?? '').toString(), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 4),
          child: Row(
            children: [
              Expanded(child: Text(tr(context, 'د ټولنې ډلې', 'Community groups'), style: const TextStyle(fontWeight: FontWeight.w700))),
              if (isAdmin)
                TextButton.icon(onPressed: _createGroup, icon: const Icon(Icons.add, size: 18), label: Text(tr(context, 'فرعي ډله', 'Add group'))),
            ],
          ),
        ),
        Expanded(
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: groups,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
              if (snapshot.hasError) return Center(child: Text(snapshot.error.toString()));
              final rows = snapshot.data ?? [];
              if (rows.isEmpty) return Center(child: Text(tr(context, 'تر اوسه فرعي ډله نشته.', 'No sub-groups yet.')));
              return ListView.separated(
                itemCount: rows.length,
                separatorBuilder: (_, __) => const Divider(height: 1, indent: 76),
                itemBuilder: (context, index) {
                  final row = rows[index];
                  final joined = row['is_joined'] == true;
                  return ListTile(
                    leading: const CircleAvatar(backgroundColor: waGreen, child: Icon(Icons.group_outlined, color: Colors.white)),
                    title: Text((row['title'] ?? '').toString()),
                    subtitle: Text(joined ? tr(context, 'د چټ غړی یاست', 'You are a chat member') : tr(context, 'د ننوتلو لپاره Join وکړئ', 'Join to open this group')),
                    trailing: joined
                        ? const Icon(Icons.chevron_right)
                        : TextButton(onPressed: busy ? null : () => _joinGroup(row), child: Text(tr(context, 'Join', 'Join'))),
                    onTap: joined
                        ? () => Navigator.push(context, MaterialPageRoute(
                            builder: (_) => ChatScreen(state: widget.state, chat: {
                              'id': row['chat_id'],
                              'name': row['title'],
                              'is_group': true,
                            }),
                          ))
                        : () => _joinGroup(row),
                  );
                },
              );
            },
          ),
        ),
      ],
    ),
  );
}

class CallsTab extends StatelessWidget {
  const CallsTab({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const CircleAvatar(
          backgroundColor: waGreen,
          child: Icon(Icons.link_rounded, color: Colors.white),
        ),
        title: Text(tr(context, 'د زنګ لینک', 'Call link')),
        subtitle: Text(tr(context, 'د زنګ خدمت تر اوسه نه دی نښلول شوی.', 'Calling service is not connected yet.')),
        onTap: () => Navigator.push(context, MaterialPageRoute(
          builder: (_) => const CallSetupScreen(),
        )),
      ),
      const Divider(height: 28),
      Text(
        tr(context, 'وروستي زنګونه', 'Recent calls'),
        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
      ),
      const SizedBox(height: 80),
      const Icon(Icons.call_end_rounded, size: 54, color: Colors.grey),
      const SizedBox(height: 14),
      Center(
        child: Text(
          tr(context, 'تر اوسه د زنګونو تاریخ نشته.', 'No call history yet.'),
          textAlign: TextAlign.center,
          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ),
      const SizedBox(height: 18),
      Center(
        child: TextButton(
          onPressed: () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => const CallSetupScreen(),
          )),
          child: Text(tr(context, 'د زنګ خدمت د فعالولو معلومات', 'How to enable calling')),
        ),
      ),
    ],
  );
}

class CallSetupScreen extends StatelessWidget {
  const CallSetupScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr(context, 'غږیز او ویډیويي زنګونه', 'Voice and video calls'))),
    body: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.video_call_outlined, color: waGreen, size: 72),
          const SizedBox(height: 20),
          Text(
            tr(context, 'د زنګ سرور ته اړتیا ده', 'A calling server is required'),
            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          Text(
            tr(
              context,
              'د واقعي غږیزو او ویډیويي زنګونو لپاره باید LiveKit یا WebRTC د خوندي Token سرور او TURN خدمت سره ونښلول شي. زاړه افشا شوي Secretونه نه کاروو.',
              'Real voice and video calls need LiveKit or WebRTC with a secure token server and TURN service. Previously exposed secrets must not be reused.',
            ),
            textAlign: TextAlign.center,
            style: TextStyle(height: 1.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    ),
  );
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.state, required this.chat});
  final AppState state;
  final Map<String, dynamic> chat;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  late final ChatService service;
  final message = TextEditingController();
  final search = TextEditingController();
  final picker = ImagePicker();
  final recorder = AudioRecorder();
  Stream<List<Map<String, dynamic>>>? stream;
  String? replyText;
  String? replyId;
  bool recording = false;
  bool sending = false;
  bool searching = false;
  String searchText = '';
  String? recordingPath;
  String get chatId => widget.chat['id'].toString();

  @override
  void initState() {
    super.initState();
    service = ChatService(widget.state.backend, widget.state.userId, demo: widget.state.demoMode);
    stream = service.messageStream(chatId).map((rows) {
      unawaited(service.markDelivered(chatId));
      unawaited(service.markRead(chatId));
      return rows;
    });
    service.markDelivered(chatId).catchError((Object _) {});
    service.markRead(chatId).catchError((Object _) {});
  }
  @override
  void dispose() { message.dispose(); search.dispose(); recorder.dispose(); super.dispose(); }
  void _notice(String value) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));

  Future<void> _sendText() async {
    final text = message.text.trim();
    if (text.isEmpty || sending) return;
    setState(() => sending = true);
    try { await service.sendMessage(chatId: chatId, content: text, replyToId: replyId); message.clear(); setState(() { replyText = null; replyId = null; }); }
    catch (error) { _notice(error.toString()); }
    finally { if (mounted) setState(() => sending = false); }
  }

  Future<void> _sendImage(ImageSource source) async {
    final file = await picker.pickImage(source: source, imageQuality: 85, maxWidth: 1800);
    if (file == null) return;
    setState(() => sending = true);
    try { final url = await widget.state.backend.upload(File(file.path)); await service.sendMessage(chatId: chatId, content: '', mediaType: 'image', mediaUrl: url, replyToId: replyId); setState(() { replyText = null; replyId = null; }); }
    catch (error) { _notice('${tr(context, 'انځور ونه لېږل شو: ', 'Image upload failed: ')}$error'); }
    finally { if (mounted) setState(() => sending = false); }
  }

  Future<void> _sendFile() async {
    final result = await FilePicker.platform.pickFiles(withData: false);
    final path = result?.files.single.path;
    if (path == null) return;
    setState(() => sending = true);
    try { final url = await widget.state.backend.upload(File(path), resourceType: 'raw'); await service.sendMessage(chatId: chatId, content: result!.files.single.name, mediaType: 'file', mediaUrl: url); }
    catch (error) { _notice(error.toString()); }
    finally { if (mounted) setState(() => sending = false); }
  }

  Future<void> _recordVoice() async {
    if (!recording) {
      try {
        if (!await recorder.hasPermission()) { _notice(tr(context, 'مایکروفون ته اجازه ورکړئ.', 'Microphone permission is required.')); return; }
        final dir = await getTemporaryDirectory();
        recordingPath = '${dir.path}/khabare-${DateTime.now().millisecondsSinceEpoch}.m4a';
        await recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc), path: recordingPath!);
        if (mounted) setState(() => recording = true);
      } catch (error) { _notice(error.toString()); }
      return;
    }
    try {
      final path = await recorder.stop();
      if (mounted) setState(() => recording = false);
      if (path == null) return;
      final url = await widget.state.backend.upload(File(path), resourceType: 'video');
      await service.sendMessage(chatId: chatId, content: tr(context, 'غږیز پیغام', 'Voice message'), mediaType: 'voice', mediaUrl: url);
    } catch (error) { _notice(error.toString()); }
  }

  Future<void> _attachments() async {
    final choice = await showModalBottomSheet<String>(context: context, showDragHandle: true, builder: (context) => SafeArea(child: Wrap(children: [
      _sheetAction(context, Icons.description, tr(context, 'سند', 'Document'), 'file'),
      _sheetAction(context, Icons.photo_camera, tr(context, 'کمره', 'Camera'), 'camera'),
      _sheetAction(context, Icons.image, tr(context, 'ګالري', 'Gallery'), 'gallery'),
    ])));
    if (choice == 'file') await _sendFile();
    if (choice == 'camera') await _sendImage(ImageSource.camera);
    if (choice == 'gallery') await _sendImage(ImageSource.gallery);
  }

  Future<void> _emoji() async {
    const emojis = ['😀','😂','😍','😊','😢','😮','🙏','👍','👏','🔥','🎉','❤️','🌹','🤝','💯'];
    final value = await showModalBottomSheet<String>(context: context, builder: (context) => SafeArea(child: Padding(padding: const EdgeInsets.all(12), child: Wrap(alignment: WrapAlignment.center, children: emojis.map((emoji) => TextButton(onPressed: () => Navigator.pop(context, emoji), child: Text(emoji, style: const TextStyle(fontSize: 28)))).toList()))));
    if (value != null) { message.text += value; message.selection = TextSelection.collapsed(offset: message.text.length); setState(() {}); }
  }

  Future<void> _messageMenu(Map<String, dynamic> row) async {
    final choice = await showModalBottomSheet<String>(context: context, showDragHandle: true, builder: (context) => SafeArea(child: Wrap(children: [
      _sheetAction(context, Icons.reply, tr(context, 'ځواب', 'Reply'), 'reply'),
      _sheetAction(context, Icons.copy, tr(context, 'کاپي', 'Copy'), 'copy'),
      _sheetAction(context, Icons.forward, tr(context, 'فارورډ', 'Forward'), 'forward'),
      _sheetAction(context, Icons.star_border, tr(context, row['is_starred'] == true ? 'ستوری لرې کول' : 'ستوری', row['is_starred'] == true ? 'Unstar' : 'Star'), 'star'),
      _sheetAction(context, Icons.delete_outline, tr(context, 'حذف', 'Delete'), 'delete'),
    ])));
    if (choice == 'reply') setState(() { replyId = row['id']?.toString(); replyText = (row['content'] ?? row['media_type'] ?? '').toString(); });
    if (choice == 'copy') { await Clipboard.setData(ClipboardData(text: (row['content'] ?? '').toString())); _notice(tr(context, 'کاپي شو.', 'Copied.')); }
    if (choice == 'star') await service.updateMessage(row['id'].toString(), starred: row['is_starred'] != true);
    if (choice == 'delete') await service.updateMessage(row['id'].toString(), deleted: true);
    if (choice == 'forward') await _forward(row);
  }

  Future<void> _forward(Map<String, dynamic> row) async {
    final rows = await service.listChats();
    if (!mounted) return;
    final selected = await showModalBottomSheet<String>(context: context, showDragHandle: true, builder: (context) => SafeArea(child: ListView(shrinkWrap: true, children: [
      Padding(padding: const EdgeInsets.all(16), child: Text(tr(context, 'چا ته یې ولېږو؟', 'Forward to?'))),
      ...rows.map((chat) => ListTile(leading: _Avatar(name: chat['name'].toString()), title: Text(chat['name'].toString()), onTap: () => Navigator.pop(context, chat['id'].toString()))),
    ])));
    if (selected == null) return;
    await service.sendMessage(chatId: selected, content: (row['content'] ?? '').toString(), mediaType: row['media_type']?.toString() ?? 'text', mediaUrl: row['media_url']?.toString());
  }

  void _info() => Navigator.push(context, MaterialPageRoute(builder: (_) => ChatInfoScreen(state: widget.state, chat: widget.chat)));

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(leading: IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.arrow_back)), titleSpacing: 0,
        title: searching ? TextField(controller: search, autofocus: true, style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(hintText: tr(context, 'په چټ کې لټون…', 'Search in chat…'), hintStyle: const TextStyle(color: Colors.white70), border: InputBorder.none, filled: false), onChanged: (value) => setState(() => searchText = value.toLowerCase()))
          : InkWell(onTap: _info, child: Row(children: [_Avatar(name: (widget.chat['name'] ?? '?').toString(), url: widget.chat['avatar_url']?.toString(), radius: 20), const SizedBox(width: 10), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text((widget.chat['name'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17)), Text(tr(context, 'آنلاین', 'online'), style: const TextStyle(fontSize: 11, color: Colors.white70))]))])),
        actions: [
          IconButton(onPressed: () => setState(() { searching = !searching; searchText = ''; search.clear(); }), icon: Icon(searching ? Icons.close : Icons.search)),
          IconButton(
            tooltip: tr(context, 'ویډیويي زنګ', 'Video call'),
            onPressed: () => Navigator.push(context, MaterialPageRoute(
              builder: (_) => const CallSetupScreen(),
            )),
            icon: const Icon(Icons.videocam_outlined),
          ),
          PopupMenuButton<String>(onSelected: (value) { if (value == 'info') _info(); if (value == 'starred') Navigator.push(context, MaterialPageRoute(builder: (_) => StarredMessagesScreen(state: widget.state, service: service))); }, itemBuilder: (context) => [
            PopupMenuItem(value: 'info', child: Text(tr(context, 'د تماس معلومات', 'Contact info'))), PopupMenuItem(value: 'starred', child: Text(tr(context, 'ستوري شوي پیغامونه', 'Starred messages'))),
          ]),
        ],
      ),
      body: Column(children: [
        Expanded(child: Container(color: _wallColor(widget.state.wallpaper, dark), child: CustomPaint(painter: DoodlePainter(dark: dark), child: StreamBuilder<List<Map<String, dynamic>>>(stream: stream, builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Text(tr(context, 'د پیغامونو لوستل ناکام شول.', 'Could not load messages.')));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final rows = snapshot.data!.where((row) => searchText.isEmpty || (row['content'] ?? '').toString().toLowerCase().contains(searchText)).toList();
          if (rows.isEmpty) return Center(child: Text(tr(context, 'د خبرو پیل وکړئ.', 'Start the conversation.')));
          return ListView.builder(padding: const EdgeInsets.fromLTRB(10, 12, 10, 16), itemCount: rows.length, itemBuilder: (context, index) => _bubble(rows[index], dark));
        })))),
        if (replyText != null) Container(color: dark ? darkSurface : Colors.white, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6), child: Row(children: [const Icon(Icons.reply, color: waGreen), const SizedBox(width: 8), Expanded(child: Text(replyText!, maxLines: 1, overflow: TextOverflow.ellipsis)), IconButton(onPressed: () => setState(() { replyText = null; replyId = null; }), icon: const Icon(Icons.close, size: 18))])),
        SafeArea(top: false, child: Container(color: dark ? darkSurface : _wallColor(widget.state.wallpaper, false), padding: const EdgeInsets.fromLTRB(7, 7, 7, 7), child: Row(children: [
          IconButton(onPressed: _emoji, icon: const Icon(Icons.emoji_emotions_outlined)),
          Expanded(child: TextField(controller: message, minLines: 1, maxLines: 5, decoration: InputDecoration(hintText: recording ? tr(context, 'ثبتېږي…', 'Recording…') : tr(context, 'پیغام ولیکئ', 'Type a message'), filled: true, fillColor: dark ? darkBg : Colors.white, border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none), contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10)), onChanged: (_) => setState(() {}))),
          IconButton(onPressed: _attachments, icon: const Icon(Icons.attach_file)), IconButton(onPressed: () => _sendImage(ImageSource.camera), icon: const Icon(Icons.camera_alt_outlined)),
          const SizedBox(width: 2), CircleAvatar(backgroundColor: waGreen, child: IconButton(onPressed: sending ? null : (message.text.trim().isNotEmpty ? _sendText : _recordVoice), color: Colors.white, icon: Icon(message.text.trim().isNotEmpty ? Icons.send : recording ? Icons.stop : Icons.mic))),
        ]))),
      ]),
    );
  }

  Widget _bubble(Map<String, dynamic> row, bool dark) {
    final mine = row['sender_id']?.toString() == widget.state.userId;
    final deleted = row['is_deleted'] == true;
    final type = row['media_type']?.toString() ?? 'text';
    final url = row['media_url']?.toString() ?? '';
    final fill = mine ? (dark ? darkOutgoing : lightOutgoing) : (dark ? darkSurface : Colors.white);
    final time = _time(row['created_at']);
    return Align(alignment: mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: GestureDetector(onLongPress: () => _messageMenu(row), child: Container(constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .82), margin: const EdgeInsets.symmetric(vertical: 3), padding: const EdgeInsets.fromLTRB(10, 7, 10, 5),
        decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.only(topLeft: const Radius.circular(11), topRight: const Radius.circular(11), bottomLeft: Radius.circular(mine ? 11 : 2), bottomRight: Radius.circular(mine ? 2 : 11)), boxShadow: const [BoxShadow(color: Color(0x11000000), blurRadius: 1, offset: Offset(0, 1))]),
        child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (row['is_starred'] == true) const Align(alignment: AlignmentDirectional.centerStart, child: Icon(Icons.star, color: Colors.amber, size: 14)),
          if (deleted) Text(tr(context, 'حذف شوی پیغام', 'Deleted message'), style: const TextStyle(fontStyle: FontStyle.italic, color: Colors.grey))
          else if (type == 'image' && url.isNotEmpty) ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network(url, width: 230, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image)))
          else if ((type == 'voice' || type == 'file') && url.isNotEmpty) Row(mainAxisSize: MainAxisSize.min, children: [Icon(type == 'voice' ? Icons.play_circle_fill : Icons.insert_drive_file, color: waGreen, size: 28), const SizedBox(width: 6), Flexible(child: Text((row['content'] ?? (type == 'voice' ? tr(context, 'غږیز پیغام', 'Voice message') : 'File')).toString(), maxLines: 2, overflow: TextOverflow.ellipsis)), IconButton(onPressed: () async { final uri = Uri.tryParse(url); if (uri != null) await launchUrl(uri, mode: LaunchMode.externalApplication); }, icon: const Icon(Icons.open_in_new, size: 17))])
          else Align(alignment: AlignmentDirectional.centerStart, child: Text((row['content'] ?? '').toString(), style: const TextStyle(fontSize: 15, height: 1.35))),
          const SizedBox(height: 3), Row(mainAxisSize: MainAxisSize.min, children: [Text(time, style: TextStyle(fontSize: 10, color: dark ? Colors.white60 : Colors.black45)), if (mine) ...[const SizedBox(width: 4), Icon(Icons.done_all, size: 15, color: row['status'] == 'read' ? const Color(0xFF53BDEB) : (dark ? Colors.white54 : Colors.black45))]]),
        ])),
    ));
  }
}

class DoodlePainter extends CustomPainter {
  DoodlePainter({required this.dark});
  final bool dark;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = (dark ? Colors.white : Colors.black).withValues(alpha: .055)..style = PaintingStyle.stroke..strokeWidth = 1.2;
    for (var x = 18.0; x < size.width; x += 92) {
      for (var y = 20.0; y < size.height; y += 105) {
        canvas.drawCircle(Offset(x, y), 7, paint);
        final path = Path()..moveTo(x + 28, y + 18)..quadraticBezierTo(x + 42, y + 4, x + 56, y + 18)..quadraticBezierTo(x + 70, y + 32, x + 84, y + 18);
        canvas.drawPath(path, paint);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x + 35, y + 51, 13, 17), const Radius.circular(4)), paint);
      }
    }
  }
  @override
  bool shouldRepaint(covariant DoodlePainter oldDelegate) => oldDelegate.dark != dark;
}

class ChatInfoScreen extends StatefulWidget {
  const ChatInfoScreen({super.key, required this.state, required this.chat});
  final AppState state;
  final Map<String, dynamic> chat;
  @override
  State<ChatInfoScreen> createState() => _ChatInfoScreenState();
}

class _ChatInfoScreenState extends State<ChatInfoScreen> {
  late bool pinned, archived, muted;
  String disappear = '';
  late final ChatService service;
  @override
  void initState() { super.initState(); service = ChatService(widget.state.backend, widget.state.userId, demo: widget.state.demoMode); pinned = widget.chat['is_pinned'] == true; archived = widget.chat['is_archived'] == true; muted = widget.chat['is_muted'] == true; disappear = widget.chat['disappear_duration']?.toString() ?? ''; }
  Future<void> _flag(String key, bool value) async {
    try { await service.updateMembership(widget.chat['id'].toString(), key, value); setState(() { if (key == 'is_pinned') pinned = value; if (key == 'is_archived') archived = value; if (key == 'is_muted') muted = value; }); }
    catch (error) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString()))); }
  }
  Future<void> _disappear() async {
    final result = await showModalBottomSheet<String>(context: context, builder: (context) => SafeArea(child: Wrap(children: [
      _sheetAction(context, Icons.timer_off, tr(context, 'بند', 'Off'), ''),
      _sheetAction(context, Icons.timer, tr(context, '۲۴ ساعته', '24 hours'), '24 hours'),
      _sheetAction(context, Icons.timer, tr(context, '۷ ورځې', '7 days'), '7 days'),
      _sheetAction(context, Icons.timer, tr(context, '۹۰ ورځې', '90 days'), '90 days'),
    ])));
    if (result == null) return;
    setState(() => disappear = result);
    if (!widget.state.demoMode && widget.state.client != null) {
      try {
        await widget.state.client!.rpc('set_chat_disappear_duration', params: {
          'p_chat_id': widget.chat['id'].toString(),
          'p_duration': result.isEmpty ? null : result,
        });
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(error.toString())),
          );
        }
      }
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(widget.chat['is_group'] == true ? tr(context, 'د ډلې معلومات', 'Group info') : tr(context, 'د تماس معلومات', 'Contact info'))), body: ListView(children: [
    const SizedBox(height: 22), Center(child: _Avatar(name: (widget.chat['name'] ?? '?').toString(), url: widget.chat['avatar_url']?.toString(), radius: 48)), const SizedBox(height: 12),
    Center(child: Text((widget.chat['name'] ?? '').toString(), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
    Center(child: Text(widget.chat['is_group'] == true ? tr(context, 'ډله', 'Group') : tr(context, 'تماس', 'Contact'))), const Divider(height: 32),
    SwitchListTile(secondary: const Icon(Icons.notifications_off_outlined), title: Text(tr(context, 'خبرتیاوې غلې کول', 'Mute notifications')), value: muted, onChanged: (value) => _flag('is_muted', value)),
    ListTile(leading: const Icon(Icons.timer_outlined), title: Text(tr(context, 'ورکېدونکي پیغامونه', 'Disappearing messages')), subtitle: Text(disappear.isEmpty ? tr(context, 'بند', 'Off') : disappear), onTap: _disappear),
    SwitchListTile(secondary: const Icon(Icons.push_pin_outlined), title: Text(tr(context, 'چټ پین کول', 'Pin chat')), value: pinned, onChanged: (value) => _flag('is_pinned', value)),
    SwitchListTile(secondary: const Icon(Icons.archive_outlined), title: Text(tr(context, 'ارشیف ته لېږل', 'Archive chat')), value: archived, onChanged: (value) => _flag('is_archived', value)),
    if (widget.chat['is_group'] != true) ...[
      ListTile(leading: const Icon(Icons.block, color: Colors.red), title: Text(tr(context, 'بندول / خلاصول', 'Block / unblock')), onTap: () async {
        try {
          final old = await service.isChatContactBlocked(widget.chat['id'].toString());
          await service.setChatContactBlocked(widget.chat['id'].toString(), !old);
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(context, old ? 'تماس خلاص شو.' : 'تماس بند شو.', old ? 'Contact unblocked.' : 'Contact blocked.'))));
        } catch (error) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
        }
      }),
      ListTile(leading: const Icon(Icons.report_gmailerrorred, color: Colors.red), title: Text(tr(context, 'راپور ورکول', 'Report')), onTap: () async {
        const reasons = <String, String>{'spam':'سپام / Spam','harassment':'ځورونه / Harassment','impersonation':'جعلي هویت / Impersonation','scam':'درغلي / Scam','other':'نور / Other'};
        final reason = await showDialog<String>(context: context, builder: (dialogContext) => SimpleDialog(
          title: Text(tr(context, 'د راپور دلیل وټاکئ', 'Choose a report reason')),
          children: reasons.entries.map((entry) => SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, entry.key),
            child: Text(entry.value),
          )).toList(),
        ));
        if (reason == null) return;
        try {
          await service.reportChatContact(chatId: widget.chat['id'].toString(), reason: reason);
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(context, 'راپور په خوندي ډول ثبت شو.', 'Your report was securely submitted.'))));
        } catch (error) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
        }
      }),
    ],
  ]));
}

class StarredMessagesScreen extends StatefulWidget {
  const StarredMessagesScreen({super.key, required this.state, required this.service});
  final AppState state;
  final ChatService service;
  @override
  State<StarredMessagesScreen> createState() => _StarredMessagesScreenState();
}

class _StarredMessagesScreenState extends State<StarredMessagesScreen> {
  late Future<List<Map<String, dynamic>>> future;
  @override
  void initState() { super.initState(); future = widget.service.starredMessages(); }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(tr(context, 'ستوري شوي پیغامونه', 'Starred messages'))), body: FutureBuilder<List<Map<String, dynamic>>>(future: future, builder: (context, snapshot) {
    if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
    if (snapshot.hasError) return Center(child: Text(snapshot.error.toString()));
    final rows = snapshot.data ?? [];
    if (rows.isEmpty) return Center(child: Text(tr(context, 'لا تر اوسه کوم پیغام ستوری شوی نه دی.', 'No starred messages yet.')));
    return ListView.builder(itemCount: rows.length, itemBuilder: (context, index) => ListTile(leading: const Icon(Icons.star, color: Colors.amber), title: Text((rows[index]['content'] ?? tr(context, 'رسنۍ', 'Media')).toString()), subtitle: Text((rows[index]['chat_name'] ?? '').toString())));
  }));
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.state});
  final AppState state;

  void _push(BuildContext context, String key) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => SettingsDetailScreen(state: state, page: key)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr(context, 'تنظیمات', 'Settings')),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => EditProfileScreen(state: state)),
              ),
              child: Row(
                children: [
                  _Avatar(
                    name: (state.profile['name'] ?? 'K').toString(),
                    url: state.profile['avatar_url']?.toString(),
                    radius: 31,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          (state.profile['name'] ?? 'خبرې').toString(),
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          (state.profile['about'] ?? 'Available').toString(),
                          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                        if ((state.profile['phone'] ?? '').toString().isNotEmpty)
                          Text(
                            (state.profile['phone'] ?? '').toString(),
                            textDirection: TextDirection.ltr,
                            style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                          ),
                      ],
                    ),
                  ),
                  const Icon(Icons.qr_code_2_rounded, size: 26),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: dark ? Colors.white12 : Colors.black12),
          _SettingTile(
            icon: Icons.key_outlined,
            title: tr(context, 'حساب او امنیت', 'Account and security'),
            subtitle: tr(context, 'ایمیل، شمېره او د اپ قلف', 'Email, phone and app lock'),
            onTap: () => _push(context, 'account'),
          ),
          _SettingTile(
            icon: Icons.lock_outline_rounded,
            title: tr(context, 'محرمیت', 'Privacy'),
            subtitle: tr(context, 'د لیدلو، انځور او لوستلو اجازه', 'Visibility, profile photo and read receipts'),
            onTap: () => _push(context, 'privacy'),
          ),
          _SettingTile(
            icon: Icons.chat_bubble_outline_rounded,
            title: tr(context, 'چټونه', 'Chats'),
            subtitle: tr(context, 'قلف شوي چټونه او شالید', 'Locked chats and wallpaper'),
            onTap: () => _push(context, 'chats'),
          ),
          _SettingTile(
            icon: Icons.face_retouching_natural,
            title: tr(context, 'اواتار', 'Avatar'),
            subtitle: tr(context, 'ایموجي او رنګ', 'Emoji and color'),
            onTap: () => _push(context, 'avatar'),
          ),
          _SettingTile(
            icon: Icons.wallpaper_outlined,
            title: tr(context, 'والپېپر', 'Wallpaper'),
            subtitle: tr(context, 'د خبرو شالید وټاکئ', 'Choose chat background'),
            onTap: () => _push(context, 'wallpaper'),
          ),
          _SettingTile(
            icon: Icons.notifications_none_rounded,
            title: tr(context, 'خبرتیاوې', 'Notifications'),
            subtitle: tr(context, 'د پیغام غږ او لړزه', 'Message tones and vibration'),
            onTap: () => _push(context, 'notifications'),
          ),
          _SettingTile(
            icon: Icons.storage_rounded,
            title: tr(context, 'حافظه او ډیټا', 'Storage and data'),
            subtitle: tr(context, 'د موقتي فایلونو د حافظې اداره', 'Manage temporary app storage'),
            onTap: () => _push(context, 'storage'),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.dark_mode_outlined),
            title: Text(tr(context, 'تیاره بڼه', 'Dark mode')),
            value: state.darkMode,
            onChanged: state.setDarkMode,
          ),
          ListTile(
            leading: const Icon(Icons.language_rounded),
            title: Text(tr(context, 'ژبه', 'Language')),
            subtitle: Text(state.language == 'ps' ? 'پښتو' : 'English'),
            onTap: () => state.setLanguage(state.language == 'ps' ? 'en' : 'ps'),
          ),
          _SettingTile(
            icon: Icons.devices_outlined,
            title: tr(context, 'نښلول شوي وسایل', 'Linked devices'),
            subtitle: tr(context, 'د دې وسیلې ناسته او د لینک حالت', 'This device session and pairing availability'),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const LinkedDevicesScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.star_border_rounded),
            title: Text(tr(context, 'ستوري شوي پیغامونه', 'Starred messages')),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => StarredMessagesScreen(
                  state: state,
                  service: ChatService(state.backend, state.userId, demo: state.demoMode),
                ),
              ),
            ),
          ),
          const Divider(height: 24),
          ListTile(
            leading: const Icon(Icons.logout_rounded, color: Colors.red),
            title: Text(
              tr(context, 'له حسابه وتل', 'Log out'),
              style: const TextStyle(color: Colors.red),
            ),
            onTap: () async {
              await state.signOut();
              if (context.mounted) Navigator.popUntil(context, (route) => route.isFirst);
            },
          ),
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Center(
              child: Text(
                'خبرې • Khabare',
                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingTile extends StatelessWidget {
  const _SettingTile({required this.icon, required this.title, required this.subtitle, required this.onTap});
  final IconData icon; final String title, subtitle; final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => ListTile(leading: Icon(icon), title: Text(title), subtitle: Text(subtitle), onTap: onTap);
}

class SettingsDetailScreen extends StatefulWidget {
  const SettingsDetailScreen({super.key, required this.state, required this.page});
  final AppState state; final String page;
  @override
  State<SettingsDetailScreen> createState() => _SettingsDetailScreenState();
}

class _SettingsDetailScreenState extends State<SettingsDetailScreen> {
  bool lastSeen = true, receipts = true, photo = true, tones = true, vibrate = true, wifi = true, mobile = false;
  bool securityNotifications = true;
  bool cacheLoading = false;
  int cacheBytes = 0;
  static const walls = [
    {'id':'default','name':'Default','light':'#EFEAE2','dark':'#0B141A'},
    {'id':'mint','name':'Mint','light':'#DCF5EC','dark':'#0B221C'},
    {'id':'sky','name':'Sky Blue','light':'#E2EEF8','dark':'#0E1B29'},
    {'id':'sand','name':'Warm Sand','light':'#F5EADC','dark':'#211A13'},
    {'id':'rose','name':'Soft Rose','light':'#F6E3EA','dark':'#24131A'},
    {'id':'slate','name':'Slate','light':'#E5E9EC','dark':'#161E24'},
  ];
  @override
  void initState() {
    super.initState(); final p = widget.state.preferences;
    lastSeen = p.getBool('privacy_last_seen') ?? true; receipts = p.getBool('privacy_receipts') ?? true; photo = p.getBool('privacy_photo') ?? true;
    tones = p.getBool('notification_tones') ?? true; vibrate = p.getBool('notification_vibrate') ?? true; wifi = p.getBool('data_wifi') ?? true; mobile = p.getBool('data_mobile') ?? false;
    securityNotifications = p.getBool('security_notifications') ?? true;
    if (widget.page == 'storage') _measureCache();
  }

  Future<void> _measureCache() async {
    if (mounted) setState(() => cacheLoading = true);
    var total = 0;
    try {
      final directory = await getTemporaryDirectory();
      if (await directory.exists()) {
        await for (final entity in directory.list(recursive: true, followLinks: false)) {
          if (entity is File) {
            try { total += await entity.length(); } catch (_) {}
          }
        }
      }
    } finally {
      if (mounted) setState(() {
        cacheBytes = total;
        cacheLoading = false;
      });
    }
  }

  String get _cacheLabel {
    if (cacheBytes < 1024) return '$cacheBytes B';
    if (cacheBytes < 1024 * 1024) return '${(cacheBytes / 1024).toStringAsFixed(1)} KB';
    return '${(cacheBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _clearTemporaryCache() async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr(context, 'موقتي فایلونه پاک کړئ؟', 'Clear temporary files?')),
        content: Text(tr(
          context,
          'یوازې د اپ موقتي فایلونه پاکېږي؛ د خبرو پیغامونه او د Cloudinary رسنۍ نه حذف کېږي.',
          'Only temporary app files are removed. Chats and Cloudinary media are not deleted.',
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(tr(context, 'لغوه', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: Text(tr(context, 'پاکول', 'Clear'))),
        ],
      ),
    );
    if (approved != true) return;
    try {
      final directory = await getTemporaryDirectory();
      if (await directory.exists()) {
        for (final entity in directory.listSync(followLinks: false)) {
          try { entity.deleteSync(recursive: true); } catch (_) {}
        }
      }
      await _measureCache();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr(context, 'موقتي حافظه پاکه شوه.', 'Temporary cache cleared.'))),
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
    }
  }
  String get title {
    switch (widget.page) {
      case 'account': return tr(context, 'حساب او امنیت', 'Account and security');
      case 'privacy': return tr(context, 'محرمیت', 'Privacy');
      case 'chats': return tr(context, 'چټونه', 'Chats');
      case 'avatar': return tr(context, 'اواتار', 'Avatar');
      case 'wallpaper': return tr(context, 'والپېپر', 'Wallpaper');
      case 'notifications': return tr(context, 'خبرتیاوې', 'Notifications');
      default: return tr(context, 'حافظه او ډیټا', 'Storage and data');
    }
  }
  Future<void> _save(String key, bool value) async {
    await widget.state.preferences.setBool(key, value);
    if (widget.page != 'privacy' || widget.state.demoMode || widget.state.client == null) return;
    final p = widget.state.preferences;
    try {
      await widget.state.client!.rpc('set_my_privacy_settings', params: {
        'p_last_seen_visible': p.getBool('privacy_last_seen') ?? true,
        'p_profile_photo_visible': p.getBool('privacy_photo') ?? true,
        'p_read_receipts_enabled': p.getBool('privacy_receipts') ?? true,
      });
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${tr(context, 'د محرمیت بدلون سرور ته ونه رسېد: ', 'Privacy update was not synced: ')}$error')),
      );
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(title)), body: ListView(children: [
    if (widget.page == 'account') ...[
      ListTile(
        leading: const Icon(Icons.email_outlined),
        title: Text(tr(context, 'د حساب ایمیل', 'Account email')),
        subtitle: Text(widget.state.user?.email ?? tr(context, 'نه دی تایید شوی', 'Not verified')),
      ),
      SwitchListTile(
        secondary: const Icon(Icons.verified_user_outlined),
        title: Text(tr(context, 'د امنیت خبرتیاوې', 'Security notifications')),
        subtitle: Text(tr(context, 'د دې وسیلې د امنیتي خبرتیاوو غوره توب', 'Security-alert preference on this device')),
        value: securityNotifications,
        onChanged: (value) async {
          setState(() => securityNotifications = value);
          await widget.state.preferences.setBool('security_notifications', value);
        },
      ),
      SwitchListTile(
        secondary: const Icon(Icons.fingerprint),
        title: Text(tr(context, 'د اپ قفل', 'App lock')),
        subtitle: Text(
          tr(
            context,
            'د ګوتې نښه، د مخ پېژندنه یا د موبایل د سکرین قلف',
            'Fingerprint, face recognition, or device screen lock',
          ),
        ),
        value: widget.state.appLockEnabled,
        onChanged: (enabled) async {
          final configured = await widget.state.configureAppLock(enabled);
          if (!configured && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  tr(
                    context,
                    'د موبایل خوندي قلف فعال کړئ او بیا هڅه وکړئ.',
                    'Set up a secure screen lock on your device and try again.',
                  ),
                ),
              ),
            );
          }
        },
      ),
      ListTile(leading: const Icon(Icons.phone_android), title: Text(tr(context, 'شمېره بدلول', 'Change number')), subtitle: Text((widget.state.profile['phone'] ?? '').toString())),
    ],
    if (widget.page == 'chats') ...[
      ListTile(
        leading: const Icon(Icons.lock_outline, color: waBright),
        title: Text(tr(context, 'قلف شوي چټونه', 'Locked chats')),
        subtitle: Text(tr(context, 'د ګوتې نښې یا د موبایل قلف له لارې', 'Protected by biometrics or device lock')),
        onTap: () => Navigator.push(context, MaterialPageRoute(
          builder: (_) => LockedChatsScreen(
            state: widget.state,
            service: ChatService(widget.state.backend, widget.state.userId, demo: widget.state.demoMode),
          ),
        )),
      ),
      ListTile(
        leading: const Icon(Icons.wallpaper_outlined),
        title: Text(tr(context, 'د چټ شالید', 'Chat wallpaper')),
        onTap: () => Navigator.push(context, MaterialPageRoute(
          builder: (_) => SettingsDetailScreen(state: widget.state, page: 'wallpaper'),
        )),
      ),
    ],
    if (widget.page == 'privacy') ...[
      SwitchListTile(value: lastSeen, title: Text(tr(context, 'وروستی ځل لیدل', 'Last seen')), onChanged: (v) { setState(() => lastSeen = v); _save('privacy_last_seen', v); }),
      SwitchListTile(value: photo, title: Text(tr(context, 'د پروفایل انځور', 'Profile photo')), onChanged: (v) { setState(() => photo = v); _save('privacy_photo', v); }),
      SwitchListTile(value: receipts, title: Text(tr(context, 'د لوستلو نښې (آبي ټک)', 'Read receipts')), onChanged: (v) { setState(() => receipts = v); _save('privacy_receipts', v); }),
    ],
    if (widget.page == 'avatar') _AvatarEditor(state: widget.state),
    if (widget.page == 'wallpaper') ...[
      Padding(padding: const EdgeInsets.all(16), child: Text(tr(context, 'والپېپر وټاکئ', 'Choose wallpaper'))),
      GridView.count(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), crossAxisCount: 2, padding: const EdgeInsets.all(14), crossAxisSpacing: 12, mainAxisSpacing: 12, childAspectRatio: 1.35,
        children: walls.map((wall) { final dark = widget.state.darkMode; final selected = widget.state.wallpaper == wall['id']; return InkWell(onTap: () => widget.state.setWallpaper(wall['id']!), child: Container(decoration: BoxDecoration(color: _parseColor(wall[dark ? 'dark' : 'light']), borderRadius: BorderRadius.circular(15), border: Border.all(color: selected ? waGreen : Colors.transparent, width: 3)), child: Center(child: Text(_wallName(context, wall['name']!))))); }).toList()),
    ],
    if (widget.page == 'notifications') ...[
      SwitchListTile(value: tones, title: Text(tr(context, 'د پیغام غږونه', 'Message tones')), onChanged: (v) { setState(() => tones = v); _save('notification_tones', v); }),
      SwitchListTile(value: vibrate, title: Text(tr(context, 'لړزه', 'Vibrate')), onChanged: (v) { setState(() => vibrate = v); _save('notification_vibrate', v); }),
    ],
    if (widget.page == 'storage') ...[
      ListTile(
        leading: const Icon(Icons.folder_open_outlined),
        title: Text(tr(context, 'د موقتي فایلونو حافظه', 'Temporary app storage')),
        subtitle: Text(cacheLoading ? tr(context, 'اندازه کېږي…', 'Calculating…') : _cacheLabel),
        trailing: IconButton(
          tooltip: tr(context, 'تازه کول', 'Refresh'),
          onPressed: _measureCache,
          icon: const Icon(Icons.refresh),
        ),
      ),
      ListTile(
        leading: const Icon(Icons.cleaning_services_outlined),
        title: Text(tr(context, 'موقتي فایلونه پاکول', 'Clear temporary files')),
        subtitle: Text(tr(context, 'پیغامونه او Cloudinary رسنۍ نه حذفوي', 'Does not delete chats or Cloudinary media')),
        onTap: _clearTemporaryCache,
      ),
      const Divider(),
      ListTile(
        leading: const Icon(Icons.info_outline),
        title: Text(tr(context, 'د ډیټا کارونې په اړه', 'About data usage')),
        subtitle: Text(tr(
          context,
          'د انټرنېټ د مصرف بشپړ شمېر لا د سرور له لوري نه محاسبه کېږي.',
          'Total network usage is not yet measured by the backend.',
        )),
      ),
    ],
  ]));
}

class _AvatarEditor extends StatefulWidget {
  const _AvatarEditor({required this.state});
  final AppState state;
  @override
  State<_AvatarEditor> createState() => _AvatarEditorState();
}

class _AvatarEditorState extends State<_AvatarEditor> {
  static const emojis = ['😊','😎','🧔','👩','🦁','🌟','📚','💻'];
  static const colors = [Color(0xFF00A884),Color(0xFF7F66FF),Color(0xFF00A5F4),Color(0xFFE26AB6),Color(0xFFFA6533)];
  String emoji = '😊'; Color color = waGreen;
  @override
  void initState() { super.initState(); emoji = widget.state.preferences.getString('avatar_emoji') ?? '😊'; color = Color(widget.state.preferences.getInt('avatar_color') ?? waGreen.toARGB32()); }
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.all(18), child: Column(children: [
    CircleAvatar(radius: 48, backgroundColor: color, child: Text(emoji, style: const TextStyle(fontSize: 42))), const SizedBox(height: 18), Text(tr(context, 'ایموجي او رنګ وټاکئ', 'Pick an emoji and color')),
    Wrap(children: emojis.map((e) => TextButton(onPressed: () => setState(() => emoji = e), child: Text(e, style: const TextStyle(fontSize: 26)))).toList()),
    Wrap(children: colors.map((c) => IconButton(onPressed: () => setState(() => color = c), icon: CircleAvatar(backgroundColor: c))).toList()),
    FilledButton(onPressed: () async { await widget.state.preferences.setString('avatar_emoji', emoji); await widget.state.preferences.setInt('avatar_color', color.toARGB32()); if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(context, 'اواتار خوندي شو.', 'Avatar saved.')))); }, child: Text(tr(context, 'اواتار خوندي کول', 'Apply avatar'))),
  ]));
}

class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key, required this.state});
  final AppState state;
  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  late final TextEditingController name, about;
  bool busy = false;
  @override
  void initState() { super.initState(); name = TextEditingController(text: widget.state.profile['name']?.toString() ?? ''); about = TextEditingController(text: widget.state.profile['about']?.toString() ?? ''); }
  @override
  void dispose() { name.dispose(); about.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(tr(context, 'پروفایل سمول', 'Edit profile'))), body: Padding(padding: const EdgeInsets.all(18), child: Column(children: [
    TextField(controller: name, maxLength: 25, decoration: InputDecoration(labelText: tr(context, 'نوم', 'Name'))), const SizedBox(height: 12),
    TextField(controller: about, maxLength: 40, decoration: InputDecoration(labelText: tr(context, 'ستاسو حال', 'About'))), const Spacer(),
    SizedBox(width: double.infinity, child: FilledButton(onPressed: busy ? null : () async { setState(() => busy = true); try { await widget.state.saveProfile(name: name.text.trim(), about: about.text.trim()); if (mounted) Navigator.pop(context); } catch (error) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString()))); } finally { if (mounted) setState(() => busy = false); } }, child: Text(tr(context, 'خوندي کول', 'Save')))),
  ])));
}

class LinkedDevicesScreen extends StatelessWidget {
  const LinkedDevicesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppStateScope.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'نښلول شوي وسایل', 'Linked devices'))),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          const SizedBox(height: 24),
          const Icon(Icons.devices_rounded, size: 64, color: waGreen),
          const SizedBox(height: 16),
          Text(
            tr(context, 'دا وسیله', 'This device'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Center(
            child: Chip(
              avatar: const Icon(Icons.check_circle, color: waBright, size: 18),
              label: Text(tr(context, 'اوسنی فعاله ناسته', 'Current active session')),
            ),
          ),
          const SizedBox(height: 22),
          ListTile(
            leading: const Icon(Icons.fingerprint),
            title: Text(tr(context, 'د وسیلې اپ قلف', 'Device app lock')),
            subtitle: Text(
              state.appLockEnabled
                  ? tr(context, 'فعال دی', 'Enabled')
                  : tr(context, 'غیرفعال دی', 'Disabled'),
            ),
          ),
          const Divider(),
          Text(
            tr(
              context,
              'د نورو موبایلونو یا کمپیوټرونو نښلول لا نه دي فعال شوي. د QR جوړول تر هغې نه ښکاره کېږي چې خوندي یوځلي Pairing Token او د سرور د تایید بهیر جوړ نه شي.',
              'Linking another phone or computer is not enabled yet. A QR code will only be shown after a secure one-time pairing token and server-side approval flow are implemented.',
            ),
            textAlign: TextAlign.center,
            style: TextStyle(height: 1.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});
  final String message; final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
    const Icon(Icons.cloud_off, size: 48), const SizedBox(height: 12), Text(tr(context, 'له سرور سره اړیکه ناکامه شوه.', 'Could not connect to the server.'), textAlign: TextAlign.center),
    Text(message, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.grey)), const SizedBox(height: 15), FilledButton(onPressed: onRetry, child: Text(tr(context, 'بیا هڅه', 'Retry'))),
  ])));
}

Color _parseColor(String? value) {
  if (value == null || value.isEmpty) return waGreen;
  try { return Color(int.parse(value.replaceFirst('#', '0xFF'))); } catch (_) { return waGreen; }
}

Color _wallColor(String id, bool dark) {
  const walls = <String, List<int>>{
    'default': [0xFFEFEAE2,0xFF0B141A], 'mint': [0xFFDCF5EC,0xFF0B221C],
    'sky': [0xFFE2EEF8,0xFF0E1B29], 'sand': [0xFFF5EADC,0xFF211A13],
    'rose': [0xFFF6E3EA,0xFF24131A], 'slate': [0xFFE5E9EC,0xFF161E24],
  };
  final pair = walls[id] ?? walls['default']!;
  return Color(pair[dark ? 1 : 0]);
}

String _wallName(BuildContext context, String name) {
  switch (name) {
    case 'Mint': return tr(context, 'پودینه', 'Mint');
    case 'Sky Blue': return tr(context, 'آسماني', 'Sky Blue');
    case 'Warm Sand': return tr(context, 'شګلن', 'Warm Sand');
    case 'Soft Rose': return tr(context, 'ګلابي', 'Soft Rose');
    case 'Slate': return tr(context, 'خړ', 'Slate');
    default: return tr(context, 'اصلي', 'Default');
  }
}
