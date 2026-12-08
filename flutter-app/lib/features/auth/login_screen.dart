import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../app/router.dart';
import '../../core/i18n/i18n.dart';
import '../../core/network/api_client.dart';
import '../../core/phone_validation.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/tokens.dart';
import '../../data/countries.dart';
import '../../shared/country_picker.dart';
import '../../shared/widgets.dart';
import 'auth_controller.dart';
import 'auth_hero_shell.dart';
import 'auth_widgets.dart';
import 'register_otp_screen.dart';

/// Where the unified auth flow is.
enum _Stage {
  /// Only the phone number is asked.
  phone,

  /// An account exists for the number → ask the password.
  password,

  /// No account for the number → finish sign-up right here.
  register,
}

/// One screen for both sign-in and sign-up, keyed by phone number:
/// enter the number → existing account asks the password, a new number
/// shows the few fields needed to create the account.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.invite});
  final String? invite;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _phone = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  String _country = 'IQ';
  int? _day, _month, _year;
  String _gender = '';
  bool _accepted = false;

  _Stage _stage = _Stage.phone;

  /// Server lacks `auth/check-phone` (older backend): we ask the password and
  /// offer sign-up as a link instead of deciding for the user.
  bool _existenceUnknown = false;
  bool _loading = false;
  String _error = '';
  bool? _otpEnabled;

  String get _dial => countryByCode(_country)?.dialCode ?? '964';

  @override
  void initState() {
    super.initState();
    _loadOtpStatus();
  }

  @override
  void dispose() {
    _phone.dispose();
    _password.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _loadOtpStatus() async {
    try {
      final data = await Api.get('otp/status', skipUnauthorized: true);
      if (!mounted) return;
      final map = data is Map ? data : <String, dynamic>{};
      final enabled = map['enabled'] == true || map['Enabled'] == true;
      final configured = map['configured'] == true || map['Configured'] == true;
      setState(() => _otpEnabled = enabled && configured);
    } catch (_) {
      if (mounted) setState(() => _otpEnabled = false);
    }
  }

  PhoneResult get _phoneCheck => validatePhone(_dial, normalizeNationalNumber(_phone.text));

  int get _daysInMonth {
    final m = _month;
    if (m == null) return 31;
    final y = _year ?? 0;
    final leap = y != 0 && (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0));
    return [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m - 1];
  }

  String get _birthDate {
    if (_day == null || _month == null || _year == null) return '';
    return '$_year-${'$_month'.padLeft(2, '0')}-${'$_day'.padLeft(2, '0')}';
  }

  void _clampDay() {
    if (_day != null && _day! > _daysInMonth) _day = _daysInMonth;
  }

  void _fail(String message) => setState(() => _error = message);

  // ——— Step 1: phone ———

  Future<void> _continueWithPhone() async {
    if (_loading) return;
    if (_phone.text.trim().isEmpty) return _fail(t('login.errPhone'));
    final check = _phoneCheck;
    if (!check.valid) return _fail(check.message.isNotEmpty ? check.message : t('register.errPhone'));

    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final data = await Api.post('auth/check-phone', {'countryCode': _dial, 'phoneNumber': check.normalized});
      final exists = data is Map && (data['exists'] == true || data['Exists'] == true);
      if (!mounted) return;
      setState(() {
        _existenceUnknown = false;
        _stage = exists ? _Stage.password : _Stage.register;
      });
    } on DioException catch (e) {
      if (!mounted) return;
      if (e.response?.statusCode == 404 || e.response?.statusCode == 405) {
        setState(() {
          _existenceUnknown = true;
          _stage = _Stage.password;
        });
      } else {
        _fail(Api.errorMessage(e, t('common.error')));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _changePhone() => setState(() {
        _stage = _Stage.phone;
        _password.clear();
        _error = '';
      });

  // ——— Step 2a: password ———

  Future<void> _login() async {
    if (_loading) return;
    if (_password.text.isEmpty) return _fail(t('login.errPassword'));
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      await ref.read(authProvider.notifier).login('$_dial${_phoneCheck.normalized}', _password.text);
      if (!mounted) return;
      final invite = takePendingInvite(widget.invite);
      await navigateAfterAuth(context, ref, invite: invite, needsProfile: ref.read(authProvider).needsProfileContact);
    } catch (e) {
      if (mounted) _fail(Api.errorMessage(e, t('common.error')));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ——— Step 2b: new account ———

  String get _registerProblem {
    if (_name.text.trim().length < 2) return t('register.errName');
    if (_password.text.length < 4) return t('register.errPassword');
    if (_birthDate.isEmpty) return t('register.errBirth');
    if (_gender.isEmpty) return t('register.errGender');
    if (!_accepted) return t('register.errAccept');
    return '';
  }

  Future<void> _register() async {
    if (_loading) return;
    final problem = _registerProblem;
    if (problem.isNotEmpty) return _fail(problem);
    final phone = _phoneCheck.normalized!;

    if (_otpEnabled == true) {
      context.push(
        '/register/otp',
        extra: RegisterOtpArgs(
          name: _name.text.trim(),
          password: _password.text,
          gender: _gender,
          birthDate: _birthDate,
          country: _country,
          countryCode: _dial,
          phoneNumber: phone,
          invite: widget.invite,
        ),
      );
      return;
    }
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      await ref.read(authProvider.notifier).register(
            _name.text.trim(),
            _password.text,
            _gender,
            _birthDate,
            country: _country,
            countryCode: _dial,
            phoneNumber: phone,
          );
      if (!mounted) return;
      final invite = takePendingInvite(widget.invite);
      await navigateAfterAuth(context, ref, invite: invite, needsProfile: ref.read(authProvider).needsProfileContact);
    } catch (e) {
      if (mounted) _fail(Api.errorMessage(e, t('common.error')));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ——— UI ———

  @override
  Widget build(BuildContext context) {
    ref.watch(localeProvider);
    void edited(_) => setState(() => _error = '');

    final (title, subtitle) = switch (_stage) {
      _Stage.phone => (t('auth.phoneTitle'), t('auth.phoneSub')),
      _Stage.password => (t('login.title'), t('auth.passwordSub')),
      _Stage.register => (t('auth.newTitle'), t('auth.newSub')),
    };

    final (String ctaLabel, VoidCallback ctaAction) = switch (_stage) {
      _Stage.phone => (t('auth.continue'), _continueWithPhone),
      _Stage.password => (t('login.submit'), _login),
      _Stage.register => (
          _otpEnabled == true ? t('otp.continueToVerify') : t('auth.createAccount'),
          _register,
        ),
    };

    final Widget body = switch (_stage) {
      _Stage.phone => Column(
          key: const ValueKey('phone'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PhoneAuthField(
              countryCode: _country,
              controller: _phone,
              autofocus: true,
              error: _error.isNotEmpty,
              onCountryChanged: (x) => setState(() {
                _country = x.code;
                _error = '';
              }),
              onChanged: edited,
              onSubmitted: (_) => _continueWithPhone(),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(t('login.phoneHint'), style: const TextStyle(fontSize: AppFontSize.label, color: kAuthBody)),
          ],
        ),
      _Stage.password => Column(
          key: const ValueKey('password'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PhoneChip(phone: '+$_dial ${_phoneCheck.normalized}', onChange: _changePhone),
            const SizedBox(height: AppSpacing.lg),
            AutofillGroup(
              child: AuthField(
                controller: _password,
                hint: t('login.password'),
                password: true,
                autofocus: true,
                autofillHints: const [AutofillHints.password],
                textInputAction: TextInputAction.done,
                onChanged: edited,
                onSubmitted: (_) => _login(),
              ),
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs, vertical: AppSpacing.sm),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => context.push('/forgot-password'),
                child: Text(
                  t('login.forgotPassword'),
                  style: const TextStyle(color: kAuthBlue, fontWeight: FontWeight.w700, fontSize: AppFontSize.bodySm),
                ),
              ),
            ),
          ],
        ),
      _Stage.register => Column(
          key: const ValueKey('register'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PhoneChip(phone: '+$_dial ${_phoneCheck.normalized}', onChange: _changePhone),
            const SizedBox(height: AppSpacing.lg),
            _NewNumberNote(text: t('auth.noAccountNote')),
            const SizedBox(height: AppSpacing.xl),
            _FieldLabel(t('register.name')),
            AuthField(
              controller: _name,
              hint: t('register.namePlaceholder'),
              maxLength: 50,
              autofocus: true,
              textInputAction: TextInputAction.next,
              onChanged: edited,
            ),
            const SizedBox(height: AppSpacing.lg),
            _FieldLabel(t('register.password')),
            AuthField(
              controller: _password,
              hint: t('register.passwordPlaceholder'),
              password: true,
              autofillHints: const [AutofillHints.newPassword],
              onChanged: edited,
            ),
            const SizedBox(height: AppSpacing.sm),
            _CheckLine(ok: _password.text.length >= 4, text: t('register.passwordPlaceholder')),
            const SizedBox(height: AppSpacing.lg),
            _FieldLabel(t('register.birthDate')),
            _BirthDateRow(
              day: _day,
              month: _month,
              year: _year,
              daysInMonth: _daysInMonth,
              onDay: (v) => setState(() {
                _day = v;
                _error = '';
              }),
              onMonth: (v) => setState(() {
                _month = v;
                _clampDay();
                _error = '';
              }),
              onYear: (v) => setState(() {
                _year = v;
                _clampDay();
                _error = '';
              }),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(t('register.birthDateHint'), style: const TextStyle(fontSize: AppFontSize.label, color: kAuthBody)),
            const SizedBox(height: AppSpacing.lg),
            _FieldLabel(t('register.gender')),
            _GenderRow(
              gender: _gender,
              onChanged: (g) => setState(() {
                _gender = g;
                _error = '';
              }),
            ),
            const SizedBox(height: AppSpacing.lg),
            LegalAcceptRow(
              accepted: _accepted,
              onChanged: (v) => setState(() {
                _accepted = v;
                _error = '';
              }),
              prefix: t('register.agreePrefix'),
              privacyLabel: t('register.privacyPolicy'),
              mid: t('register.agreeMid'),
              termsLabel: t('register.termsOfService'),
              onPrivacy: () => context.push('/privacy'),
              onTerms: () => context.push('/terms'),
            ),
          ],
        ),
    };

    final page = AuthHeroShell(
      heroAsset: 'assets/images/auth_login_hero.jpg',
      heroFraction: _stage == _Stage.register ? 0.18 : 0.32,
      onBack: _stage == _Stage.phone ? null : _changePhone,
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AuthHeroTitle(title: title, subtitle: subtitle),
            const SizedBox(height: AppSpacing.xxl),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: SlideTransition(
                  position: Tween(begin: const Offset(0, 0.04), end: Offset.zero).animate(anim),
                  child: child,
                ),
              ),
              child: body,
            ),
            if (_error.isNotEmpty) ...[const SizedBox(height: AppSpacing.md), AuthError(_error)],
            const SizedBox(height: AppSpacing.xl),
            AuthPillCta(label: ctaLabel, loading: _loading, onTap: ctaAction),
            if (_stage == _Stage.password && _existenceUnknown) ...[
              const SizedBox(height: AppSpacing.lg),
              Center(
                child: TextButton(
                  onPressed: () => setState(() {
                    _stage = _Stage.register;
                    _error = '';
                  }),
                  child: Text(
                    t('auth.noAccountCreate'),
                    style: const TextStyle(color: kAuthBlue, fontWeight: FontWeight.w700, fontSize: AppFontSize.body),
                  ),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.xl),
            LegalLinks(
              privacy: t('login.privacyPolicy'),
              terms: t('login.termsOfService'),
              onPrivacy: () => context.push('/privacy'),
              onTerms: () => context.push('/terms'),
            ),
          ],
        ),
      ),
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _stage != _Stage.phone) _changePhone();
      },
      child: Stack(fit: StackFit.expand, children: [page, LoaderOverlay(show: _loading, text: t('common.loading'))]),
    );
  }
}

/// The number being used, with a way to fix it.
class _PhoneChip extends StatelessWidget {
  const _PhoneChip({required this.phone, required this.onChange});
  final String phone;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    // The number is always LTR, but it should sit next to the icon (the row's start side).
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.sm, AppSpacing.sm),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F4F8),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(children: [
        const Icon(LucideIcons.phone, size: AppIconSize.sm, color: kAuthBlue),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Text(
            phone,
            textDirection: TextDirection.ltr,
            textAlign: rtl ? TextAlign.right : TextAlign.left,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: AppFontSize.bodyLg, fontWeight: FontWeight.w700, color: kAuthTitle),
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          child: InkWell(
            onTap: onChange,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.xs + 2),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(LucideIcons.pencil, size: AppIconSize.xs, color: kAuthBlue),
                const SizedBox(width: AppSpacing.xs),
                Text(
                  t('auth.changeNumber'),
                  style: const TextStyle(fontSize: AppFontSize.bodySm, fontWeight: FontWeight.w700, color: kAuthBlue),
                ),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

/// "No account for this number yet — fill in a few details."
class _NewNumberNote extends StatelessWidget {
  const _NewNumberNote({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [kAuthBlue.withValues(alpha: 0.08), kAuthPurple.withValues(alpha: 0.10)]),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: kAuthBlue.withValues(alpha: 0.22)),
      ),
      child: Row(children: [
        const Icon(LucideIcons.userPlus, size: AppIconSize.md, color: kAuthBlue),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: AppFontSize.bodySm, fontWeight: FontWeight.w600, color: kAuthTitle, height: 1.5),
          ),
        ),
      ]),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
        child: Text(text, style: const TextStyle(fontSize: AppFontSize.body, fontWeight: FontWeight.w700, color: kAuthTitle)),
      );
}

/// A requirement that ticks green once met.
class _CheckLine extends StatelessWidget {
  const _CheckLine({required this.ok, required this.text});
  final bool ok;
  final String text;

  @override
  Widget build(BuildContext context) {
    final color = ok ? const Color(0xFF16A34A) : kAuthBody;
    return Row(children: [
      Icon(ok ? LucideIcons.circleCheck : LucideIcons.circle, size: AppIconSize.xs, color: color),
      const SizedBox(width: AppSpacing.xs + 2),
      Text(text, style: TextStyle(fontSize: AppFontSize.label, fontWeight: FontWeight.w600, color: color)),
    ]);
  }
}

class _BirthDateRow extends StatelessWidget {
  const _BirthDateRow({
    required this.day,
    required this.month,
    required this.year,
    required this.daysInMonth,
    required this.onDay,
    required this.onMonth,
    required this.onYear,
  });
  final int? day, month, year;
  final int daysInMonth;
  final ValueChanged<int?> onDay, onMonth, onYear;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now().year;
    return Row(children: [
      Expanded(
        flex: 10,
        child: DateSelect(hint: t('register.day'), value: day, items: [for (var d = 1; d <= daysInMonth; d++) d], onChanged: onDay),
      ),
      const SizedBox(width: AppSpacing.sm),
      Expanded(
        flex: 12,
        child: DateSelect(hint: t('register.month'), value: month, items: [for (var m = 1; m <= 12; m++) m], onChanged: onMonth),
      ),
      const SizedBox(width: AppSpacing.sm),
      Expanded(
        flex: 14,
        child: DateSelect(
          hint: t('register.year'),
          value: year,
          items: [for (var y = now - 18; y >= now - 120; y--) y],
          onChanged: onYear,
        ),
      ),
    ]);
  }
}

class _GenderRow extends StatelessWidget {
  const _GenderRow({required this.gender, required this.onChanged});
  final String gender;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.xs),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F4F8),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(children: [
        for (final g in [
          ('male', t('register.male'), LucideIcons.user),
          ('female', t('register.female'), LucideIcons.users),
          ('other', t('register.other'), LucideIcons.circleUser),
        ])
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: GestureDetector(
                onTap: () => onChanged(g.$1),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  height: 60,
                  decoration: BoxDecoration(
                    color: gender == g.$1 ? Colors.white : Colors.transparent,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    boxShadow: gender == g.$1
                        ? const [BoxShadow(color: Color(0x140A1931), blurRadius: 8, offset: Offset(0, 2))]
                        : null,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(g.$3, size: AppIconSize.sm, color: gender == g.$1 ? kAuthBlue : kAuthBody),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        g.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppFontSize.label,
                          fontWeight: FontWeight.w700,
                          color: gender == g.$1 ? kAuthBlue : kAuthBody,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}
