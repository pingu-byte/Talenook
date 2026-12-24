import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'screens/auth_screen.dart';
import 'screens/home_screen.dart';
import 'l10n/tr.dart';
import 'services/app_settings.dart';
import 'theme/app_theme.dart';

import 'services/connection.dart';

// These come from supabase.env.json when you run:
//   flutter run -d chrome --dart-define-from-file=supabase.env.json
const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabaseKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(url: supabaseUrl, publishableKey: supabaseKey);
  await Connection.start();
  runApp(const TalenookApp());
}

class TalenookApp extends StatelessWidget {
  const TalenookApp({super.key});
  
  @override
  Widget build(BuildContext context) {
    // Rebuilds the app when you switch dark mode or language in Settings.
    return ListenableBuilder(
      listenable: Listenable.merge([
        AppSettings.themeMode,
        AppSettings.language,
      ]),
      builder: (context, _) => MaterialApp(
        title: 'Talenook',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: AppSettings.themeMode.value,
        // Makes tr(context, ...) work on every screen.
        builder: (context, child) =>
            Translations(language: AppSettings.language.value, child: child!),
        home: const AuthGate(),
      ),
    );
  }
}

/// Shows the sign-in screen or the app, and switches automatically
/// whenever someone signs in or out.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = Supabase.instance.client.auth;
    return StreamBuilder<AuthState>(
      stream: auth.onAuthStateChange,
      builder: (context, snapshot) {
        // Supabase remembers the last sign-in, so returning users skip this.
        final session = snapshot.data?.session ?? auth.currentSession;
        return session == null ? const AuthScreen() : const HomeScreen();
      },
    );
  }
}
