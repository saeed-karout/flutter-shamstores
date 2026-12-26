import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../services/auth_service.dart';
import '../utils/constants.dart';
import '../widgets/ui.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _hidden = true;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    if (await context.read<AuthService>().login(_email.text, _password.text)) {
      TextInput.finishAutofillContext();
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final text = Theme.of(context).textTheme;
    final notice = auth.error ?? (auth.sessionExpired ? 'انتهت جلستك. سجّل دخولك لتكمل' : null);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: AppColors.ink,
        body: SafeArea(
          bottom: false,
          child: Column(children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Row(children: [
                  Expanded(
                    child: Text('طلبك التالي\nأقرب مما تظن',
                        style: text.displaySmall?.copyWith(color: AppColors.go, fontSize: 31)),
                  ),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Image.asset('assets/images/logo.png', width: 72, height: 72, filterQuality: FilterQuality.medium, excludeFromSemantics: true),
                  ),
                ]),
              ),
            ),
            Flexible(
              flex: 3,
              child: Container(
                width: double.infinity,
                height: double.infinity,
                decoration: const BoxDecoration(
                    color: AppColors.paper, borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(24, 30, 24, 24 + MediaQuery.paddingOf(context).bottom),
                  child: AutofillGroup(
                    child: Form(
                      key: _form,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Text('دخول السائق', style: text.headlineSmall),
                        const SizedBox(height: 18),
                        if (notice != null) ...[
                          Semantics(
                            liveRegion: true,
                            child: Panel(
                              color: const Color(0xFFFDEEEE),
                              borderColor: AppColors.error.withValues(alpha: 0.35),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              child: Row(children: [
                                const Icon(Icons.error_outline_rounded, color: AppColors.error, size: 21),
                                const SizedBox(width: 10),
                                Expanded(child: Text(notice, style: const TextStyle(fontWeight: FontWeight.w600))),
                              ]),
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],
                        TextFormField(
                          controller: _email,
                          enabled: !auth.isLoading,
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                          autofillHints: const [AutofillHints.username, AutofillHints.email],
                          autocorrect: false,
                          textDirection: TextDirection.ltr,
                          decoration: const InputDecoration(
                              labelText: 'البريد الإلكتروني', prefixIcon: Icon(Icons.alternate_email_rounded)),
                          validator: (v) => RegExp(r'^\S+@\S+\.\S+$').hasMatch(v?.trim() ?? '')
                              ? null
                              : 'اكتب بريدك كاملاً، مثل name@example.com',
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _password,
                          enabled: !auth.isLoading,
                          obscureText: _hidden,
                          textInputAction: TextInputAction.done,
                          autofillHints: const [AutofillHints.password],
                          textDirection: TextDirection.ltr,
                          onFieldSubmitted: (_) => _submit(),
                          decoration: InputDecoration(
                            labelText: 'كلمة المرور',
                            prefixIcon: const Icon(Icons.lock_outline_rounded),
                            suffixIcon: IconButton(
                              tooltip: _hidden ? 'أظهر كلمة المرور' : 'أخفِ كلمة المرور',
                              icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                              onPressed: () => setState(() => _hidden = !_hidden),
                            ),
                          ),
                          validator: (v) => (v ?? '').isEmpty ? 'اكتب كلمة المرور' : null,
                        ),
                        const SizedBox(height: 22),
                        BusyButton(label: 'ادخل', busy: auth.isLoading, onPressed: _submit),
                        const SizedBox(height: 16),
                        Text('لا حساب لك أو نسيت كلمة المرور؟ يضيفك المحل ويعيد ضبطها من لوحته.',
                            textAlign: TextAlign.center, style: text.bodySmall),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
