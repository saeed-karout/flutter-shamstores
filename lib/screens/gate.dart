import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/auth_service.dart';
import '../utils/constants.dart';
import 'login_screen.dart';
import 'shell.dart';

/// بابٌ واحد يقرّر: شاشة البدء، أم الدخول، أم التطبيق.
///
/// انتهاء الجلسة يصل من أيّ شاشة. فالبابُ يتبع حالة الدخول وحدها، ويغلق ما
/// فوقه من شاشات — لا تبقى رحلةُ سائقٍ خرج مفتوحةً فوق شاشة الدخول.
class Gate extends StatefulWidget {
  const Gate({super.key});

  @override
  State<Gate> createState() => _GateState();
}

class _GateState extends State<Gate> {
  bool _restoring = true;
  bool _wasIn = false;

  @override
  void initState() {
    super.initState();
    context.read<AuthService>().restore().whenComplete(() {
      if (mounted) setState(() => _restoring = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = context.select<AuthService, bool>((a) => a.isAuthenticated);
    if (_wasIn && !signedIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
      });
    }
    _wasIn = signedIn;
    if (_restoring && !signedIn) return const _Splash();
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      child: signedIn ? const Shell() : const LoginScreen(),
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppColors.ink,
        body: Center(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: Image.asset('assets/images/logo.png', width: 96, height: 96, filterQuality: FilterQuality.medium, semanticLabel: AppConfig.appName),
          ),
        ),
      );
}
