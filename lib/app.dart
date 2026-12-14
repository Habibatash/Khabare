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
import 'services/chat_service.dart';

const waGreen = Color(0xFF008069);
const waBright = Color(0xFF25D366);
const darkBg = Color(0xFF0B141A);
const darkSurface = Color(0xFF202C33);
const darkOutgoing = Color(0xFF005C4B);
const lightWall = Color(0xFFEFEAE2);
const lightOutgoing = Color(0xFFD9FDD3);

String tr(BuildContext context, String ps, String en) =>
    AppStateScope.of(context).language == 'ps' ? ps : en;

class AppState extends ChangeNotifier {
  AppState(this.backend, this.preferences) {
    darkMode = preferences.getBool('dark_mode') ?? false;
    language = preferences.getString('language') ?? 'ps';
    wallpaper = preferences.getString('wallpaper') ?? 'default';
  }

  final KhabareBackend backend;
  final SharedPreferences preferences;
  User? user;
  Map<String, dynamic> profile = {};
  bool demoMode = false;
  bool profileReady = false;
  bool darkMode = false;
  String language = 'ps';
  String wallpaper = 'default';
  String pendingPhone = '';

  SupabaseClient? get client => backend.client;
  String get userId => demoMode ? 'demo-user' : (user?.id ?? '');

  Future<void> restore() async {
    user = backend.currentUser;
    if (user != null && client != null) {
      try {
        final row = await client!.from('profiles').select().eq('id', user!.id).maybeSingle();
        if (row != null) {
          profile = Map<String, dynamic>.from(row);
          profileReady = true;
        }
      } catch (_) {
        profileReady = false;
      }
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
    final savedPhone = current.phone ??
        (pendingPhone.isNotEmpty
            ? pendingPhone
            : (profile['phone'] ?? current.userMetadata?['phone'] ?? ''));

    final data = <String, dynamic>{
      'id': current.id,
      'phone': savedPhone,
      'name': name,
      'about': about,
      'avatar_url': avatarUrl ?? profile['avatar_url'],
      'is_online': true,
      'last_seen': DateTime.now().toUtc().toIso8601String(),
    };
    await client!.from('profiles').upsert(data);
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

  Future<void> signOut() async {
    if (!demoMode && client != null) await client!.auth.signOut();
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
        backgroundColor: dark ? darkSurface : waGreen,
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
            child: child ?? const SizedBox.shrink(),
          ),
          home: RootGate(state: state),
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
    final phone = '$prefix$digits';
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

  Future<void> _verify() async {
    final token = otp.text.trim();
    final validLength = token.length == 6 || token.length == 8;
    final numericOnly = token.codeUnits.every((digit) => digit >= 48 && digit <= 57);
    if (!validLength || !numericOnly) {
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

      if (existingProfile != null &&
          (existingProfile['phone'] ?? '').toString() != widget.phone) {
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
              'د تایید کوډ ناسم دی یا وخت یې پای ته رسېدلی. بشپړ ۸ عددي کوډ له ایمیل څخه ولیکئ او نوی کوډ وغواړئ.',
              'The code is invalid or expired. Enter the full 8-digit code from the email, or request a new code.',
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
  bool searching = false;
  String query = '';
  late final ChatService chats;

  @override
  void initState() {
    super.initState();
    chats = ChatService(widget.state.backend, widget.state.userId, demo: widget.state.demoMode);
  }

  @override
  Widget build(BuildContext context) {
    final labels = [tr(context, 'چټونه', 'Chats'), tr(context, 'تازه', 'Updates'), tr(context, 'ټولنې', 'Communities'), tr(context, 'زنګونه', 'Calls')];
    return Scaffold(
      appBar: AppBar(
        title: searching ? TextField(autofocus: true, style: const TextStyle(color: Colors.white),
          cursorColor: Colors.white, decoration: InputDecoration(hintText: tr(context, 'لټون', 'Search'), hintStyle: const TextStyle(color: Colors.white70), border: InputBorder.none, filled: false),
          onChanged: (value) => setState(() => query = value)) : Text(labels[tab]),
        actions: [
          if (searching) IconButton(onPressed: () => setState(() { searching = false; query = ''; }), icon: const Icon(Icons.close))
          else ...[
            if (tab == 0) IconButton(onPressed: () => setState(() => searching = true), icon: const Icon(Icons.search)),
            IconButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsScreen(state: widget.state))), icon: const Icon(Icons.more_vert)),
          ],
        ],
      ),
      body: IndexedStack(index: tab, children: [
        ChatsTab(state: widget.state, service: chats, query: query),
        UpdatesTab(state: widget.state, service: chats),
        CommunitiesTab(state: widget.state, service: chats),
        CallsTab(state: widget.state),
      ]),
      bottomNavigationBar: NavigationBar(selectedIndex: tab, onDestinationSelected: (value) => setState(() { tab = value; searching = false; query = ''; }), destinations: [
        NavigationDestination(icon: const Icon(Icons.chat_bubble_outline), selectedIcon: const Icon(Icons.chat_bubble), label: labels[0]),
        NavigationDestination(icon: const Icon(Icons.circle_outlined), selectedIcon: const Icon(Icons.circle), label: labels[1]),
        NavigationDestination(icon: const Icon(Icons.groups_outlined), selectedIcon: const Icon(Icons.groups), label: labels[2]),
        NavigationDestination(icon: const Icon(Icons.call_outlined), selectedIcon: const Icon(Icons.call), label: labels[3]),
      ]),
      floatingActionButton: tab == 0 ? FloatingActionButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => NewChatScreen(state: widget.state, service: chats))), child: const Icon(Icons.add_comment)) : null,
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
  @override
  void initState() { super.initState(); future = widget.service.listChats(); }
  void reload() => setState(() => future = widget.service.listChats());

  Future<void> _open(Map<String, dynamic> chat) async {
    try { await widget.service.markRead(chat['id'].toString()); } catch (_) {}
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
      _sheetAction(context, Icons.delete_outline, tr(context, 'چټ ړنګول', 'Delete chat'), 'delete'),
    ])));
    if (action == null) return;
    final id = chat['id'].toString();
    try {
      if (action == 'pin') await widget.service.updateMembership(id, 'is_pinned', chat['is_pinned'] != true);
      if (action == 'archive') await widget.service.updateMembership(id, 'is_archived', chat['is_archived'] != true);
      if (action == 'mute') await widget.service.updateMembership(id, 'is_muted', chat['is_muted'] != true);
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
      final visible = rows.where((chat) {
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
          _Chip(label: tr(context, 'ارشیف', 'Archived'), value: 'archived', selected: filter, onTap: _setFilter),
        ])),
        Expanded(child: RefreshIndicator(onRefresh: () async => reload(), child: visible.isEmpty
          ? ListView(children: [const SizedBox(height: 110), const Icon(Icons.chat_bubble_outline, size: 48), const SizedBox(height: 12), Center(child: Text(tr(context, 'دلته لا کوم چټ نشته.', 'No chats here yet.')))])
          : ListView.separated(itemCount: visible.length, separatorBuilder: (_, __) => const Divider(height: 1, indent: 76), itemBuilder: (context, index) {
              final chat = visible[index];
              final unread = (chat['unread'] as int? ?? 0) + (widget.state.preferences.getInt('unread_${chat['id']}') ?? 0);
              return ListTile(
                onTap: () => _open(chat), onLongPress: () => _menu(chat),
                leading: _Avatar(name: (chat['name'] ?? '?').toString(), url: chat['avatar_url']?.toString()),
                title: Row(children: [Expanded(child: Text((chat['name'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))), if (chat['is_pinned'] == true) const Icon(Icons.push_pin, size: 15)]),
                subtitle: Text((chat['last_preview'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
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
  Widget build(BuildContext context) => Padding(padding: const EdgeInsetsDirectional.only(end: 7), child: ChoiceChip(
    label: Text(label), selected: selected == value, onSelected: (_) => onTap(value), showCheckmark: false, side: BorderSide.none,
    selectedColor: Theme.of(context).brightness == Brightness.dark ? darkOutgoing : lightOutgoing,
  ));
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
      ListTile(leading: const CircleAvatar(backgroundColor: waGreen, child: Icon(Icons.person_add, color: Colors.white)), title: Text(tr(context, 'نوی تماس', 'New contact')),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => NewContactScreen(service: widget.service)))),
      const Divider(height: 1),
      Expanded(child: FutureBuilder<List<Map<String, dynamic>>>(future: future, builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError) return Center(child: Text(tr(context, 'لټون ناکام شو.', 'Search failed.')));
        final people = snapshot.data ?? [];
        if (people.isEmpty) return Center(child: Text(tr(context, 'کاروونکی ونه موندل شو.', 'No users found.')));
        return ListView.builder(itemCount: people.length, itemBuilder: (context, index) {
          final person = people[index];
          return ListTile(leading: _Avatar(name: (person['name'] ?? '?').toString(), url: person['avatar_url']?.toString()),
            title: Text((person['name'] ?? '').toString()), subtitle: Text((person['phone'] ?? '').toString()), onTap: () => _open(person));
        });
      })),
    ]),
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
  const GroupComposerScreen({super.key, required this.state, required this.service, required this.broadcast});
  final AppState state;
  final ChatService service;
  final bool broadcast;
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
    if (selected.isEmpty) { _notice(tr(context, 'لږ تر لږه یو تماس وټاکئ.', 'Select at least one contact.')); return; }
    if (name.text.trim().isEmpty) { _notice(tr(context, 'نوم ولیکئ.', 'Enter a name.')); return; }
    try {
      if (widget.broadcast) {
        for (final id in selected) {
          final target = {'id': id, 'name': name.text.trim()};
          final chatId = await widget.service.createDirectChat(target);
          await widget.service.sendMessage(chatId: chatId, content: name.text.trim());
        }
      } else {
        await widget.service.createGroup(name.text.trim(), selected.toList());
      }
      if (!mounted) return;
      Navigator.popUntil(context, (route) => route.isFirst);
    } catch (error) { _notice(error.toString()); }
  }
  void _notice(String value) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.broadcast ? tr(context, 'نوی بروډکاسټ', 'New broadcast') : tr(context, 'نوې ډله', 'New group'))),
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
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => StatusViewerScreen(status: row))),
      )),
      if (statuses.isEmpty) Padding(padding: const EdgeInsets.all(28), child: Text(tr(context, 'تر اوسه نوي سټېټسونه نشته.', 'No recent updates yet.'), textAlign: TextAlign.center)),
      const Divider(), ListTile(leading: const Icon(Icons.newspaper), title: Text(tr(context, 'چینلونه', 'Channels')), subtitle: Text(tr(context, 'د خبرونو او خوښې منځپانګې چینلونه', 'News and interest channels'))),
    ]));
  });
}

class StatusViewerScreen extends StatelessWidget {
  const StatusViewerScreen({super.key, required this.status});
  final Map<String, dynamic> status;
  @override
  Widget build(BuildContext context) {
    final color = _parseColor(status['bg_color']?.toString());
    final media = status['media_url']?.toString() ?? '';
    return Scaffold(backgroundColor: darkBg, body: SafeArea(child: Stack(fit: StackFit.expand, children: [
      if (media.isNotEmpty) Image.network(media, fit: BoxFit.contain) else Container(color: color, alignment: Alignment.center, padding: const EdgeInsets.all(28), child: Text((status['content'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w600))),
      Positioned(top: 10, left: 12, right: 12, child: Row(children: [const Expanded(child: LinearProgressIndicator(value: 1, color: Colors.white, backgroundColor: Colors.white38)), IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, color: Colors.white))])),
      Positioned(top: 55, left: 18, child: Text((status['name'] ?? '').toString(), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
    ])));
  }
}

class CommunitiesTab extends StatefulWidget {
  const CommunitiesTab({super.key, required this.state, required this.service});
  final AppState state;
  final ChatService service;
  @override
  State<CommunitiesTab> createState() => _CommunitiesTabState();
}

class _CommunitiesTabState extends State<CommunitiesTab> {
  late Future<List<Map<String, dynamic>>> future;
  @override
  void initState() { super.initState(); future = widget.service.listChats(); }
  void reload() => setState(() => future = widget.service.listChats());
  Future<void> _createCommunity() async {
    final name = TextEditingController();
    final result = await showDialog<String>(context: context, builder: (context) => AlertDialog(
      title: Text(tr(context, 'نوې ټولنه', 'New community')),
      content: TextField(controller: name, decoration: InputDecoration(hintText: tr(context, 'د ټولنې نوم', 'Community name'))),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr(context, 'لغوه', 'Cancel'))), FilledButton(onPressed: () => Navigator.pop(context, name.text.trim()), child: Text(tr(context, 'جوړول', 'Create')))],
    ));
    name.dispose();
    if (result == null || result.isEmpty) return;
    try { await widget.service.createGroup(result, []); reload(); } catch (error) { _notice(error.toString()); }
  }
  void _notice(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, dynamic>>>(future: future, builder: (context, snapshot) {
    final groups = (snapshot.data ?? []).where((row) => row['is_group'] == true).toList();
    return ListView(children: [
      ListTile(leading: const CircleAvatar(backgroundColor: waGreen, child: Icon(Icons.groups, color: Colors.white)), title: Text(tr(context, 'نوې ټولنه', 'New community')),
        subtitle: Text(tr(context, 'ډلې سره یو ځای کړئ', 'Bring groups together')), onTap: _createCommunity),
      const Divider(), Padding(padding: const EdgeInsets.all(16), child: Text(tr(context, 'ستاسو ډلې او ټولنې', 'Your groups and communities'), style: const TextStyle(fontWeight: FontWeight.w700))),
      if (groups.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Text(tr(context, 'تر اوسه کومه ډله نشته.', 'No groups yet.'), textAlign: TextAlign.center)),
      ...groups.map((group) => ListTile(leading: _Avatar(name: (group['name'] ?? '?').toString()), title: Text((group['name'] ?? '').toString()), subtitle: Text(tr(context, 'غړي او فرعي ډلې', 'Members and sub-groups')),
        trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(state: widget.state, chat: group))))),
      Padding(padding: const EdgeInsets.all(16), child: OutlinedButton.icon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => GroupComposerScreen(state: widget.state, service: widget.service, broadcast: false))), icon: const Icon(Icons.add), label: Text(tr(context, 'نوې ډله جوړه کړئ', 'Create a new group')))),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(tr(context, 'د ورکړل شوي سکیما له مخې ټولنې د ډلو په chats جدول کې ثبتېږي.', 'Communities are represented by group chats because the supplied schema has no separate communities table.'), style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant))),
    ]);
  });
}

class CallsTab extends StatelessWidget {
  const CallsTab({super.key, required this.state});
  final AppState state;
  @override
  Widget build(BuildContext context) {
    const calls = [('احمد', 'call_received', '09:02'), ('کورنۍ', 'call_made', 'پرون'), ('زرمنه', 'videocam', 'یکشنبه')];
    return ListView(children: [
      ListTile(leading: const CircleAvatar(backgroundColor: waGreen, child: Icon(Icons.link, color: Colors.white)), title: Text(tr(context, 'د زنګ لینک جوړول', 'Create call link')),
        subtitle: Text(tr(context, 'د یوځای کېدو لپاره لینک شریک کړئ', 'Share a link to join')), onTap: () async {
          final link = 'https://khabare.app/call/${DateTime.now().millisecondsSinceEpoch}';
          await Clipboard.setData(ClipboardData(text: link));
          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(context, 'د زنګ لینک کاپي شو.', 'Call link copied.'))));
        }),
      const Divider(), Padding(padding: const EdgeInsets.all(16), child: Text(tr(context, 'وروستي زنګونه', 'Recent calls'), style: const TextStyle(fontWeight: FontWeight.w700))),
      ...calls.map((call) => ListTile(leading: _Avatar(name: call.$1), title: Text(call.$1), subtitle: Text(call.$3),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SimulatedCallScreen(name: call.$1, video: false))), icon: const Icon(Icons.call, color: waGreen)),
          IconButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SimulatedCallScreen(name: call.$1, video: true))), icon: const Icon(Icons.videocam, color: waGreen)),
        ]))),
      Padding(padding: const EdgeInsets.all(16), child: Text(tr(context, 'زنګونه نمونه‌ییز دي؛ په سکیما کې د زنګونو د تاریخ جدول نشته.', 'Calls are simulated because the supplied schema has no call-history table.'), style: const TextStyle(fontSize: 12))),
    ]);
  }
}

class SimulatedCallScreen extends StatefulWidget {
  const SimulatedCallScreen({super.key, required this.name, required this.video});
  final String name;
  final bool video;
  @override
  State<SimulatedCallScreen> createState() => _SimulatedCallScreenState();
}

class _SimulatedCallScreenState extends State<SimulatedCallScreen> {
  Timer? timer;
  int seconds = 0;
  bool muted = false;
  bool speaker = false;
  @override
  void initState() { super.initState(); timer = Timer.periodic(const Duration(seconds: 1), (_) { if (mounted) setState(() => seconds++); }); }
  @override
  void dispose() { timer?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(backgroundColor: darkBg, body: SafeArea(child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
    const SizedBox(height: 25), Column(children: [CircleAvatar(radius: 50, backgroundColor: waGreen, child: Text(String.fromCharCodes(widget.name.runes.take(1)), style: const TextStyle(color: Colors.white, fontSize: 34))),
      const SizedBox(height: 18), Text(widget.name, style: const TextStyle(color: Colors.white, fontSize: 24)), const SizedBox(height: 8),
      Text(widget.video ? tr(context, 'د ویډیو زنګ نمونه', 'Video call preview') : '${tr(context, 'زنګ وهل کېږي', 'Calling')}  ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}', style: const TextStyle(color: Colors.white70))]),
    Padding(padding: const EdgeInsets.only(bottom: 30), child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
      _CallControl(icon: muted ? Icons.mic_off : Icons.mic, label: tr(context, 'مایک', 'Mute'), onTap: () => setState(() => muted = !muted)),
      _CallControl(icon: speaker ? Icons.volume_up : Icons.volume_down, label: tr(context, 'غږ', 'Speaker'), onTap: () => setState(() => speaker = !speaker)),
      _CallControl(icon: Icons.call_end, label: tr(context, 'پای', 'End'), color: Colors.red, onTap: () => Navigator.pop(context)),
    ])),
  ])));
}

class _CallControl extends StatelessWidget {
  const _CallControl({required this.icon, required this.label, required this.onTap, this.color = waGreen});
  final IconData icon; final String label; final VoidCallback onTap; final Color color;
  @override
  Widget build(BuildContext context) => Column(children: [CircleAvatar(radius: 27, backgroundColor: color, child: IconButton(onPressed: onTap, color: Colors.white, icon: Icon(icon))),
    const SizedBox(height: 7), Text(label, style: const TextStyle(color: Colors.white70))]);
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
  void initState() { super.initState(); service = ChatService(widget.state.backend, widget.state.userId, demo: widget.state.demoMode); stream = service.messageStream(chatId); service.markRead(chatId).catchError((Object _) {}); }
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
          IconButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SimulatedCallScreen(name: (widget.chat['name'] ?? '').toString(), video: true))), icon: const Icon(Icons.videocam_outlined)),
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
      try { await widget.state.client!.from('chats').update({'disappear_duration': result.isEmpty ? null : result}).eq('id', widget.chat['id'].toString()); }
      catch (error) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString()))); }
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
    ListTile(leading: const Icon(Icons.block, color: Colors.red), title: Text(tr(context, 'بندول / خلاصول', 'Block / unblock')), onTap: () async {
      final key = 'blocked_${widget.chat['id']}'; final old = widget.state.preferences.getBool(key) ?? false; await widget.state.preferences.setBool(key, !old);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(context, old ? 'تماس خلاص شو.' : 'تماس بند شو.', old ? 'Contact unblocked.' : 'Contact blocked.'))));
    }),
    ListTile(leading: const Icon(Icons.report_gmailerrorred, color: Colors.red), title: Text(tr(context, 'راپور ورکول', 'Report')), onTap: () => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(context, 'راپور ثبت شو.', 'Report submitted.'))))),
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
  void _push(BuildContext context, String key) => Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsDetailScreen(state: state, page: key)));
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(tr(context, 'تنظیمات', 'Settings'))), body: ListView(children: [
    ListTile(leading: _Avatar(name: (state.profile['name'] ?? 'K').toString(), url: state.profile['avatar_url']?.toString(), radius: 29), title: Text((state.profile['name'] ?? 'خبرې').toString()), subtitle: Text((state.profile['about'] ?? 'Available').toString()), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => EditProfileScreen(state: state)))),
    const Divider(),
    _SettingTile(icon: Icons.person_outline, title: tr(context, 'حساب', 'Account'), subtitle: tr(context, 'امنیت او شمېره', 'Security and number'), onTap: () => _push(context, 'account')),
    _SettingTile(icon: Icons.lock_outline, title: tr(context, 'محرمیت', 'Privacy'), subtitle: tr(context, 'وروستی ځل لیدل او د لوستلو نښې', 'Last seen and read receipts'), onTap: () => _push(context, 'privacy')),
    _SettingTile(icon: Icons.face_retouching_natural, title: tr(context, 'اواتار', 'Avatar'), subtitle: tr(context, 'ایموجي او رنګ', 'Emoji and color'), onTap: () => _push(context, 'avatar')),
    _SettingTile(icon: Icons.wallpaper, title: tr(context, 'والپېپر', 'Wallpaper'), subtitle: tr(context, 'د چټ شالید وټاکئ', 'Choose chat background'), onTap: () => _push(context, 'wallpaper')),
    _SettingTile(icon: Icons.notifications_none, title: tr(context, 'خبرتیاوې', 'Notifications'), subtitle: tr(context, 'د پیغام غږ او لړزه', 'Message tones and vibration'), onTap: () => _push(context, 'notifications')),
    _SettingTile(icon: Icons.storage, title: tr(context, 'حافظه او ډیټا', 'Storage and data'), subtitle: tr(context, 'اتومات ډاونلوډ', 'Auto-download'), onTap: () => _push(context, 'storage')),
    SwitchListTile(secondary: const Icon(Icons.dark_mode_outlined), title: Text(tr(context, 'تیاره بڼه', 'Dark mode')), value: state.darkMode, onChanged: state.setDarkMode),
    ListTile(leading: const Icon(Icons.language), title: Text(tr(context, 'ژبه', 'Language')), subtitle: Text(state.language == 'ps' ? 'پښتو' : 'English'), onTap: () => state.setLanguage(state.language == 'ps' ? 'en' : 'ps')),
    _SettingTile(icon: Icons.devices, title: tr(context, 'نښلول شوي وسایل', 'Linked devices'), subtitle: tr(context, 'د وسیلو معلومات', 'Device information'), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LinkedDevicesScreen()))),
    ListTile(leading: const Icon(Icons.star_border), title: Text(tr(context, 'ستوري شوي پیغامونه', 'Starred messages')), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => StarredMessagesScreen(state: state, service: ChatService(state.backend, state.userId, demo: state.demoMode))))),
    ListTile(leading: const Icon(Icons.logout, color: Colors.red), title: Text(tr(context, 'له حسابه وتل', 'Log out'), style: const TextStyle(color: Colors.red)), onTap: () async { await state.signOut(); if (context.mounted) Navigator.popUntil(context, (route) => route.isFirst); }),
  ]));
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
  }
  String get title {
    switch (widget.page) {
      case 'account': return tr(context, 'حساب', 'Account');
      case 'privacy': return tr(context, 'محرمیت', 'Privacy');
      case 'avatar': return tr(context, 'اواتار', 'Avatar');
      case 'wallpaper': return tr(context, 'والپېپر', 'Wallpaper');
      case 'notifications': return tr(context, 'خبرتیاوې', 'Notifications');
      default: return tr(context, 'حافظه او ډیټا', 'Storage and data');
    }
  }
  Future<void> _save(String key, bool value) => widget.state.preferences.setBool(key, value);
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(title)), body: ListView(children: [
    if (widget.page == 'account') ...[
      ListTile(leading: const Icon(Icons.security), title: Text(tr(context, 'د امنیت خبرتیاوې', 'Security notifications')), subtitle: Text(tr(context, 'فعال', 'On'))),
      ListTile(leading: const Icon(Icons.password), title: Text(tr(context, 'دوه پړاویز تایید', 'Two-step verification')), subtitle: Text(tr(context, 'اختیاري PIN تنظیم کړئ', 'Set an optional PIN')), onTap: _pinDialog),
      ListTile(leading: const Icon(Icons.phone_android), title: Text(tr(context, 'شمېره بدلول', 'Change number')), subtitle: Text((widget.state.profile['phone'] ?? '').toString())),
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
      SwitchListTile(value: wifi, title: Text(tr(context, 'پر وای‌فای اتومات ډاونلوډ', 'Auto-download on Wi-Fi')), onChanged: (v) { setState(() => wifi = v); _save('data_wifi', v); }),
      SwitchListTile(value: mobile, title: Text(tr(context, 'پر موبایل ډیټا اتومات ډاونلوډ', 'Auto-download on mobile data')), onChanged: (v) { setState(() => mobile = v); _save('data_mobile', v); }),
      ListTile(leading: const Icon(Icons.cleaning_services), title: Text(tr(context, 'د رسنیو حافظه پاکول', 'Clear media cache')), onTap: () async { final dir = await getTemporaryDirectory(); if (await dir.exists()) { for (final entity in dir.listSync()) { try { entity.deleteSync(recursive: true); } catch (_) {} } } if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(context, 'د موقتي حافظې پاکول بشپړ شول.', 'Temporary cache cleared.')))); }),
    ],
  ]));

  Future<void> _pinDialog() async {
    final controller = TextEditingController();
    final value = await showDialog<String>(context: context, builder: (context) => AlertDialog(title: Text(tr(context, 'دوه پړاویز PIN', 'Two-step PIN')),
      content: TextField(controller: controller, maxLength: 6, keyboardType: TextInputType.number, decoration: const InputDecoration(hintText: '••••••')),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr(context, 'لغوه', 'Cancel'))), FilledButton(onPressed: () => Navigator.pop(context, controller.text), child: Text(tr(context, 'خوندي کول', 'Save')))]));
    if (value != null && value.length >= 4) await widget.state.preferences.setString('account_pin', value);
    controller.dispose();
  }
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
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(tr(context, 'نښلول شوي وسایل', 'Linked devices'))), body: ListView(padding: const EdgeInsets.all(18), children: [
    const SizedBox(height: 24), const Icon(Icons.devices, size: 65, color: waGreen), const SizedBox(height: 18), Text(tr(context, 'خپل حساب پر نورو وسایلو وکاروئ.', 'Use your account on other devices.'), textAlign: TextAlign.center), const SizedBox(height: 18),
    OutlinedButton.icon(onPressed: () => showDialog<void>(context: context, builder: (context) => AlertDialog(title: Text(tr(context, 'وسیله ونښلوئ', 'Link a device')), content: Column(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.qr_code_2, size: 145), Text(tr(context, 'دا QR یوازې د نمونې لپاره دی او حقیقي وسیله نه نښلوي.', 'This preview QR does not perform real device pairing.'))]), actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr(context, 'بندول', 'Close')))])), icon: const Icon(Icons.qr_code_scanner), label: Text(tr(context, 'وسیله ونښلوئ', 'Link a device'))),
    const Divider(height: 38), ListTile(leading: const Icon(Icons.computer), title: Text(tr(context, 'دا وسیله', 'This device')), subtitle: Text(tr(context, 'فعاله ناسته', 'Active session')), trailing: const Icon(Icons.check_circle, color: waBright)),
  ]));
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
).hasMatch(token);
    if (!validLength || !numericOnly) {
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
        token: otp.text.trim(),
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

      if (existingProfile != null &&
          (existingProfile['phone'] ?? '').toString() != widget.phone) {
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
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
    } catch (error) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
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
        Text(tr(context, 'د ایمیل شپږ عددي کوډ ولیکئ', 'Enter the six-digit email code')),
        const SizedBox(height: 16),
        TextField(
          controller: otp,
          maxLength: 6,
          autofocus: true,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          textDirection: TextDirection.ltr,
          decoration: const InputDecoration(hintText: '000000'),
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
  bool searching = false;
  String query = '';
  late final ChatService chats;

  @override
  void initState() {
    super.initState();
    chats = ChatService(widget.state.backend, widget.state.userId, demo: widget.state.demoMode);
  }

  @override
  Widget build(BuildContext context) {
    final labels = [tr(context, 'چټونه', 'Chats'), tr(context, 'تازه', 'Updates'), tr(context, 'ټولنې', 'Communities'), tr(context, 'زنګونه', 'Calls')];
    return Scaffold(
      appBar: AppBar(
        title: searching ? TextField(autofocus: true, style: const TextStyle(color: Colors.white),
          cursorColor: Colors.white, decoration: InputDecoration(hintText: tr(context, 'لټون', 'Search'), hintStyle: const TextStyle(color: Colors.white70), border: InputBorder.none, filled: false),
          onChanged: (value) => setState(() => query = value)) : Text(labels[tab]),
        actions: [
          if (searching) IconButton(onPressed: () => setState(() { searching = false; query = ''; }), icon: const Icon(Icons.close))
          else ...[
            if (tab == 0) IconButton(onPressed: () => setState(() => searching = true), icon: const Icon(Icons.search)),
            IconButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsScreen(state: widget.state))), icon: const Icon(Icons.more_vert)),
          ],
        ],
      ),
      body: IndexedStack(index: tab, children: [
        ChatsTab(state: widget.state, service: chats, query: query),
        UpdatesTab(state: widget.state, service: chats),
        CommunitiesTab(state: widget.state, service: chats),
        CallsTab(state: widget.state),
      ]),
      bottomNavigationBar: NavigationBar(selectedIndex: tab, onDestinationSelected: (value) => setState(() { tab = value; searching = false; query = ''; }), destinations: [
        NavigationDestination(icon: const Icon(Icons.chat_bubble_outline), selectedIcon: const Icon(Icons.chat_bubble), label: labels[0]),
        NavigationDestination(icon: const Icon(Icons.circle_outlined), selectedIcon: const Icon(Icons.circle), label: labels[1]),
        NavigationDestination(icon: const Icon(Icons.groups_outlined), selectedIcon: const Icon(Icons.groups), label: labels[2]),
        NavigationDestination(icon: const Icon(Icons.call_outlined), selectedIcon: const Icon(Icons.call), label: labels[3]),
      ]),
      floatingActionButton: tab == 0 ? FloatingActionButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => NewChatScreen(state: widget.state, service: chats))), child: const Icon(Icons.add_comment)) : null,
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
  @override
  void initState() { super.initState(); future = widget.service.listChats(); }
  void reload() => setState(() => future = widget.service.listChats());

  Future<void> _open(Map<String, dynamic> chat) async {
    try { await widget.service.markRead(chat['id'].toString()); } catch (_) {}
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
      _sheetAction(context, Icons.delete_outline, tr(context, 'چټ ړنګول', 'Delete chat'), 'delete'),
    ])));
    if (action == null) return;
    final id = chat['id'].toString();
    try {
      if (action == 'pin') await widget.service.updateMembership(id, 'is_pinned', chat['is_pinned'] != true);
      if (action == 'archive') await widget.service.updateMembership(id, 'is_archived', chat['is_archived'] != true);
      if (action == 'mute') await widget.service.updateMembership(id, 'is_muted', chat['is_muted'] != true);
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
      final visible = rows.where((chat) {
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
          _Chip(label: tr(context, 'ارشیف', 'Archived'), value: 'archived', selected: filter, onTap: _setFilter),
        ])),
        Expanded(child: RefreshIndicator(onRefresh: () async => reload(), child: visible.isEmpty
          ? ListView(children: [const SizedBox(height: 110), const Icon(Icons.chat_bubble_outline, size: 48), const SizedBox(height: 12), Center(child: Text(tr(context, 'دلته لا کوم چټ نشته.', 'No chats here yet.')))])
          : ListView.separated(itemCount: visible.length, separatorBuilder: (_, __) => const Divider(height: 1, indent: 76), itemBuilder: (context, index) {
              final chat = visible[index];
              final unread = (chat['unread'] as int? ?? 0) + (widget.state.preferences.getInt('unread_${chat['id']}') ?? 0);
              return ListTile(
                onTap: () => _open(chat), onLongPress: () => _menu(chat),
                leading: _Avatar(name: (chat['name'] ?? '?').toString(), url: chat['avatar_url']?.toString()),
                title: Row(children: [Expanded(child: Text((chat['name'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))), if (chat['is_pinned'] == true) const Icon(Icons.push_pin, size: 15)]),
                subtitle: Text((chat['last_preview'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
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
  Widget build(BuildContext context) => Padding(padding: const EdgeInsetsDirectional.only(end: 7), child: ChoiceChip(
    label: Text(label), selected: selected == value, onSelected: (_) => onTap(value), showCheckmark: false, side: BorderSide.none,
    selectedColor: Theme.of(context).brightness == Brightness.dark ? darkOutgoing : lightOutgoing,
  ));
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
      ListTile(leading: const CircleAvatar(backgroundColor: waGreen, child: Icon(Icons.person_add, color: Colors.white)), title: Text(tr(context, 'نوی تماس', 'New contact')),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => NewContactScreen(service: widget.service)))),
      const Divider(height: 1),
      Expanded(child: FutureBuilder<List<Map<String, dynamic>>>(future: future, builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError) return Center(child: Text(tr(context, 'لټون ناکام شو.', 'Search failed.')));
        final people = snapshot.data ?? [];
        if (people.isEmpty) return Center(child: Text(tr(context, 'کاروونکی ونه موندل شو.', 'No users found.')));
        return ListView.builder(itemCount: people.length, itemBuilder: (context, index) {
          final person = people[index];
          return ListTile(leading: _Avatar(name: (person['name'] ?? '?').toString(), url: person['avatar_url']?.toString()),
            title: Text((person['name'] ?? '').toString()), subtitle: Text((person['phone'] ?? '').toString()), onTap: () => _open(person));
        });
      })),
    ]),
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
  const GroupComposerScreen({super.key, required this.state, required this.service, required this.broadcast});
  final AppState state;
  final ChatService service;
  final bool broadcast;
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
    if (selected.isEmpty) { _notice(tr(context, 'لږ تر لږه یو تماس وټاکئ.', 'Select at least one contact.')); return; }
    if (name.text.trim().isEmpty) { _notice(tr(context, 'نوم ولیکئ.', 'Enter a name.')); return; }
    try {
      if (widget.broadcast) {
        for (final id in selected) {
          final target = {'id': id, 'name': name.text.trim()};
          final chatId = await widget.service.createDirectChat(target);
          await widget.service.sendMessage(chatId: chatId, content: name.text.trim());
        }
      } else {
        await widget.service.createGroup(name.text.trim(), selected.toList());
      }
      if (!mounted) return;
      Navigator.popUntil(context, (route) => route.isFirst);
    } catch (error) { _notice(error.toString()); }
  }
  void _notice(String value) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.broadcast ? tr(context, 'نوی بروډکاسټ', 'New broadcast') : tr(context, 'نوې ډله', 'New group'))),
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
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => StatusViewerScreen(status: row))),
      )),
      if (statuses.isEmpty) Padding(padding: const EdgeInsets.all(28), child: Text(tr(context, 'تر اوسه نوي سټېټسونه نشته.', 'No recent updates yet.'), textAlign: TextAlign.center)),
      const Divider(), ListTile(leading: const Icon(Icons.newspaper), title: Text(tr(context, 'چینلونه', 'Channels')), subtitle: Text(tr(context, 'د خبرونو او خوښې منځپانګې چینلونه', 'News and interest channels'))),
    ]));
  });
}

class StatusViewerScreen extends StatelessWidget {
  const StatusViewerScreen({super.key, required this.status});
  final Map<String, dynamic> status;
  @override
  Widget build(BuildContext context) {
    final color = _parseColor(status['bg_color']?.toString());
    final media = status['media_url']?.toString() ?? '';
    return Scaffold(backgroundColor: darkBg, body: SafeArea(child: Stack(fit: StackFit.expand, children: [
      if (media.isNotEmpty) Image.network(media, fit: BoxFit.contain) else Container(color: color, alignment: Alignment.center, padding: const EdgeInsets.all(28), child: Text((status['content'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w600))),
      Positioned(top: 10, left: 12, right: 12, child: Row(children: [const Expanded(child: LinearProgressIndicator(value: 1, color: Colors.white, backgroundColor: Colors.white38)), IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, color: Colors.white))])),
      Positioned(top: 55, left: 18, child: Text((status['name'] ?? '').toString(), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
    ])));
  }
}

class CommunitiesTab extends StatefulWidget {
  const CommunitiesTab({super.key, required this.state, required this.service});
  final AppState state;
  final ChatService service;
  @override
  State<CommunitiesTab> createState() => _CommunitiesTabState();
}

class _CommunitiesTabState extends State<CommunitiesTab> {
  late Future<List<Map<String, dynamic>>> future;
  @override
  void initState() { super.initState(); future = widget.service.listChats(); }
  void reload() => setState(() => future = widget.service.listChats());
  Future<void> _createCommunity() async {
    final name = TextEditingController();
    final result = await showDialog<String>(context: context, builder: (context) => AlertDialog(
      title: Text(tr(context, 'نوې ټولنه', 'New community')),
      content: TextField(controller: name, decoration: InputDecoration(hintText: tr(context, 'د ټولنې نوم', 'Community name'))),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr(context, 'لغوه', 'Cancel'))), FilledButton(onPressed: () => Navigator.pop(context, name.text.trim()), child: Text(tr(context, 'جوړول', 'Create')))],
    ));
    name.dispose();
    if (result == null || result.isEmpty) return;
    try { await widget.service.createGroup(result, []); reload(); } catch (error) { _notice(error.toString()); }
  }
  void _notice(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, dynamic>>>(future: future, builder: (context, snapshot) {
    final groups = (snapshot.data ?? []).where((row) => row['is_group'] == true).toList();
    return ListView(children: [
      ListTile(leading: const CircleAvatar(backgroundColor: waGreen, child: Icon(Icons.groups, color: Colors.white)), title: Text(tr(context, 'نوې ټولنه', 'New community')),
        subtitle: Text(tr(context, 'ډلې سره یو ځای کړئ', 'Bring groups together')), onTap: _createCommunity),
      const Divider(), Padding(padding: const EdgeInsets.all(16), child: Text(tr(context, 'ستاسو ډلې او ټولنې', 'Your groups and communities'), style: const TextStyle(fontWeight: FontWeight.w700))),
      if (groups.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Text(tr(context, 'تر اوسه کومه ډله نشته.', 'No groups yet.'), textAlign: TextAlign.center)),
      ...groups.map((group) => ListTile(leading: _Avatar(name: (group['name'] ?? '?').toString()), title: Text((group['name'] ?? '').toString()), subtitle: Text(tr(context, 'غړي او فرعي ډلې', 'Members and sub-groups')),
        trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(state: widget.state, chat: group))))),
      Padding(padding: const EdgeInsets.all(16), child: OutlinedButton.icon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => GroupComposerScreen(state: widget.state, service: widget.service, broadcast: false))), icon: const Icon(Icons.add), label: Text(tr(context, 'نوې ډله جوړه کړئ', 'Create a new group')))),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(tr(context, 'د ورکړل شوي سکیما له مخې ټولنې د ډلو په chats جدول کې ثبتېږي.', 'Communities are represented by group chats because the supplied schema has no separate communities table.'), style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant))),
    ]);
  });
}

class CallsTab extends StatelessWidget {
  const CallsTab({super.key, required this.state});
  final AppState state;
  @override
  Widget build(BuildContext context) {
    const calls = [('احمد', 'call_received', '09:02'), ('کورنۍ', 'call_made', 'پرون'), ('زرمنه', 'videocam', 'یکشنبه')];
    return ListView(children: [
      ListTile(leading: const CircleAvatar(backgroundColor: waGreen, child: Icon(Icons.link, color: Colors.white)), title: Text(tr(context, 'د زنګ لینک جوړول', 'Create call link')),
        subtitle: Text(tr(context, 'د یوځای کېدو لپاره لینک شریک کړئ', 'Share a link to join')), onTap: () async {
          final link = 'https://khabare.app/call/${DateTime.now().millisecondsSinceEpoch}';
          await Clipboard.setData(ClipboardData(text: link));
          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(context, 'د زنګ لینک کاپي شو.', 'Call link copied.'))));
        }),
      const Divider(), Padding(padding: const EdgeInsets.all(16), child: Text(tr(context, 'وروستي زنګونه', 'Recent calls'), style: const TextStyle(fontWeight: FontWeight.w700))),
      ...calls.map((call) => ListTile(leading: _Avatar(name: call.$1), title: Text(call.$1), subtitle: Text(call.$3),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SimulatedCallScreen(name: call.$1, video: false))), icon: const Icon(Icons.call, color: waGreen)),
          IconButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SimulatedCallScreen(name: call.$1, video: true))), icon: const Icon(Icons.videocam, color: waGreen)),
        ]))),
      Padding(padding: const EdgeInsets.all(16), child: Text(tr(context, 'زنګونه نمونه‌ییز دي؛ په سکیما کې د زنګونو د تاریخ جدول نشته.', 'Calls are simulated because the supplied schema has no call-history table.'), style: const TextStyle(fontSize: 12))),
    ]);
  }
}

class SimulatedCallScreen extends StatefulWidget {
  const SimulatedCallScreen({super.key, required this.name, required this.video});
  final String name;
  final bool video;
  @override
  State<SimulatedCallScreen> createState() => _SimulatedCallScreenState();
}

class _SimulatedCallScreenState extends State<SimulatedCallScreen> {
  Timer? timer;
  int seconds = 0;
  bool muted = false;
  bool speaker = false;
  @override
  void initState() { super.initState(); timer = Timer.periodic(const Duration(seconds: 1), (_) { if (mounted) setState(() => seconds++); }); }
  @override
  void dispose() { timer?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(backgroundColor: darkBg, body: SafeArea(child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
    const SizedBox(height: 25), Column(children: [CircleAvatar(radius: 50, backgroundColor: waGreen, child: Text(String.fromCharCodes(widget.name.runes.take(1)), style: const TextStyle(color: Colors.white, fontSize: 34))),
      const SizedBox(height: 18), Text(widget.name, style: const TextStyle(color: Colors.white, fontSize: 24)), const SizedBox(height: 8),
      Text(widget.video ? tr(context, 'د ویډیو زنګ نمونه', 'Video call preview') : '${tr(context, 'زنګ وهل کېږي', 'Calling')}  ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}', style: const TextStyle(color: Colors.white70))]),
    Padding(padding: const EdgeInsets.only(bottom: 30), child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
      _CallControl(icon: muted ? Icons.mic_off : Icons.mic, label: tr(context, 'مایک', 'Mute'), onTap: () => setState(() => muted = !muted)),
      _CallControl(icon: speaker ? Icons.volume_up : Icons.volume_down, label: tr(context, 'غږ', 'Speaker'), onTap: () => setState(() => speaker = !speaker)),
      _CallControl(icon: Icons.call_end, label: tr(context, 'پای', 'End'), color: Colors.red, onTap: () => Navigator.pop(context)),
    ])),
  ])));
}

class _CallControl extends StatelessWidget {
  const _CallControl({required this.icon, required this.label, required this.onTap, this.color = waGreen});
  final IconData icon; final String label; final VoidCallback onTap; final Color color;
  @override
  Widget build(BuildContext context) => Column(children: [CircleAvatar(radius: 27, backgroundColor: color, child: IconButton(onPressed: onTap, color: Colors.white, icon: Icon(icon))),
    const SizedBox(height: 7), Text(label, style: const TextStyle(color: Colors.white70))]);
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
  void initState() { super.initState(); service = ChatService(widget.state.backend, widget.state.userId, demo: widget.state.demoMode); stream = service.messageStream(chatId); service.markRead(chatId).catchError((Object _) {}); }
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
          IconButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SimulatedCallScreen(name: (widget.chat['name'] ?? '').toString(), video: true))), icon: const Icon(Icons.videocam_outlined)),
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
      try { await widget.state.client!.from('chats').update({'disappear_duration': result.isEmpty ? null : result}).eq('id', widget.chat['id'].toString()); }
      catch (error) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString()))); }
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
    ListTile(leading: const Icon(Icons.block, color: Colors.red), title: Text(tr(context, 'بندول / خلاصول', 'Block / unblock')), onTap: () async {
      final key = 'blocked_${widget.chat['id']}'; final old = widget.state.preferences.getBool(key) ?? false; await widget.state.preferences.setBool(key, !old);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(context, old ? 'تماس خلاص شو.' : 'تماس بند شو.', old ? 'Contact unblocked.' : 'Contact blocked.'))));
    }),
    ListTile(leading: const Icon(Icons.report_gmailerrorred, color: Colors.red), title: Text(tr(context, 'راپور ورکول', 'Report')), onTap: () => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(context, 'راپور ثبت شو.', 'Report submitted.'))))),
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
  void _push(BuildContext context, String key) => Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsDetailScreen(state: state, page: key)));
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(tr(context, 'تنظیمات', 'Settings'))), body: ListView(children: [
    ListTile(leading: _Avatar(name: (state.profile['name'] ?? 'K').toString(), url: state.profile['avatar_url']?.toString(), radius: 29), title: Text((state.profile['name'] ?? 'خبرې').toString()), subtitle: Text((state.profile['about'] ?? 'Available').toString()), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => EditProfileScreen(state: state)))),
    const Divider(),
    _SettingTile(icon: Icons.person_outline, title: tr(context, 'حساب', 'Account'), subtitle: tr(context, 'امنیت او شمېره', 'Security and number'), onTap: () => _push(context, 'account')),
    _SettingTile(icon: Icons.lock_outline, title: tr(context, 'محرمیت', 'Privacy'), subtitle: tr(context, 'وروستی ځل لیدل او د لوستلو نښې', 'Last seen and read receipts'), onTap: () => _push(context, 'privacy')),
    _SettingTile(icon: Icons.face_retouching_natural, title: tr(context, 'اواتار', 'Avatar'), subtitle: tr(context, 'ایموجي او رنګ', 'Emoji and color'), onTap: () => _push(context, 'avatar')),
    _SettingTile(icon: Icons.wallpaper, title: tr(context, 'والپېپر', 'Wallpaper'), subtitle: tr(context, 'د چټ شالید وټاکئ', 'Choose chat background'), onTap: () => _push(context, 'wallpaper')),
    _SettingTile(icon: Icons.notifications_none, title: tr(context, 'خبرتیاوې', 'Notifications'), subtitle: tr(context, 'د پیغام غږ او لړزه', 'Message tones and vibration'), onTap: () => _push(context, 'notifications')),
    _SettingTile(icon: Icons.storage, title: tr(context, 'حافظه او ډیټا', 'Storage and data'), subtitle: tr(context, 'اتومات ډاونلوډ', 'Auto-download'), onTap: () => _push(context, 'storage')),
    SwitchListTile(secondary: const Icon(Icons.dark_mode_outlined), title: Text(tr(context, 'تیاره بڼه', 'Dark mode')), value: state.darkMode, onChanged: state.setDarkMode),
    ListTile(leading: const Icon(Icons.language), title: Text(tr(context, 'ژبه', 'Language')), subtitle: Text(state.language == 'ps' ? 'پښتو' : 'English'), onTap: () => state.setLanguage(state.language == 'ps' ? 'en' : 'ps')),
    _SettingTile(icon: Icons.devices, title: tr(context, 'نښلول شوي وسایل', 'Linked devices'), subtitle: tr(context, 'د وسیلو معلومات', 'Device information'), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LinkedDevicesScreen()))),
    ListTile(leading: const Icon(Icons.star_border), title: Text(tr(context, 'ستوري شوي پیغامونه', 'Starred messages')), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => StarredMessagesScreen(state: state, service: ChatService(state.backend, state.userId, demo: state.demoMode))))),
    ListTile(leading: const Icon(Icons.logout, color: Colors.red), title: Text(tr(context, 'له حسابه وتل', 'Log out'), style: const TextStyle(color: Colors.red)), onTap: () async { await state.signOut(); if (context.mounted) Navigator.popUntil(context, (route) => route.isFirst); }),
  ]));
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
  }
  String get title {
    switch (widget.page) {
      case 'account': return tr(context, 'حساب', 'Account');
      case 'privacy': return tr(context, 'محرمیت', 'Privacy');
      case 'avatar': return tr(context, 'اواتار', 'Avatar');
      case 'wallpaper': return tr(context, 'والپېپر', 'Wallpaper');
      case 'notifications': return tr(context, 'خبرتیاوې', 'Notifications');
      default: return tr(context, 'حافظه او ډیټا', 'Storage and data');
    }
  }
  Future<void> _save(String key, bool value) => widget.state.preferences.setBool(key, value);
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(title)), body: ListView(children: [
    if (widget.page == 'account') ...[
      ListTile(leading: const Icon(Icons.security), title: Text(tr(context, 'د امنیت خبرتیاوې', 'Security notifications')), subtitle: Text(tr(context, 'فعال', 'On'))),
      ListTile(leading: const Icon(Icons.password), title: Text(tr(context, 'دوه پړاویز تایید', 'Two-step verification')), subtitle: Text(tr(context, 'اختیاري PIN تنظیم کړئ', 'Set an optional PIN')), onTap: _pinDialog),
      ListTile(leading: const Icon(Icons.phone_android), title: Text(tr(context, 'شمېره بدلول', 'Change number')), subtitle: Text((widget.state.profile['phone'] ?? '').toString())),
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
      SwitchListTile(value: wifi, title: Text(tr(context, 'پر وای‌فای اتومات ډاونلوډ', 'Auto-download on Wi-Fi')), onChanged: (v) { setState(() => wifi = v); _save('data_wifi', v); }),
      SwitchListTile(value: mobile, title: Text(tr(context, 'پر موبایل ډیټا اتومات ډاونلوډ', 'Auto-download on mobile data')), onChanged: (v) { setState(() => mobile = v); _save('data_mobile', v); }),
      ListTile(leading: const Icon(Icons.cleaning_services), title: Text(tr(context, 'د رسنیو حافظه پاکول', 'Clear media cache')), onTap: () async { final dir = await getTemporaryDirectory(); if (await dir.exists()) { for (final entity in dir.listSync()) { try { entity.deleteSync(recursive: true); } catch (_) {} } } if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(context, 'د موقتي حافظې پاکول بشپړ شول.', 'Temporary cache cleared.')))); }),
    ],
  ]));

  Future<void> _pinDialog() async {
    final controller = TextEditingController();
    final value = await showDialog<String>(context: context, builder: (context) => AlertDialog(title: Text(tr(context, 'دوه پړاویز PIN', 'Two-step PIN')),
      content: TextField(controller: controller, maxLength: 6, keyboardType: TextInputType.number, decoration: const InputDecoration(hintText: '••••••')),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr(context, 'لغوه', 'Cancel'))), FilledButton(onPressed: () => Navigator.pop(context, controller.text), child: Text(tr(context, 'خوندي کول', 'Save')))]));
    if (value != null && value.length >= 4) await widget.state.preferences.setString('account_pin', value);
    controller.dispose();
  }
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
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(tr(context, 'نښلول شوي وسایل', 'Linked devices'))), body: ListView(padding: const EdgeInsets.all(18), children: [
    const SizedBox(height: 24), const Icon(Icons.devices, size: 65, color: waGreen), const SizedBox(height: 18), Text(tr(context, 'خپل حساب پر نورو وسایلو وکاروئ.', 'Use your account on other devices.'), textAlign: TextAlign.center), const SizedBox(height: 18),
    OutlinedButton.icon(onPressed: () => showDialog<void>(context: context, builder: (context) => AlertDialog(title: Text(tr(context, 'وسیله ونښلوئ', 'Link a device')), content: Column(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.qr_code_2, size: 145), Text(tr(context, 'دا QR یوازې د نمونې لپاره دی او حقیقي وسیله نه نښلوي.', 'This preview QR does not perform real device pairing.'))]), actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr(context, 'بندول', 'Close')))])), icon: const Icon(Icons.qr_code_scanner), label: Text(tr(context, 'وسیله ونښلوئ', 'Link a device'))),
    const Divider(height: 38), ListTile(leading: const Icon(Icons.computer), title: Text(tr(context, 'دا وسیله', 'This device')), subtitle: Text(tr(context, 'فعاله ناسته', 'Active session')), trailing: const Icon(Icons.check_circle, color: waBright)),
  ]));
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
