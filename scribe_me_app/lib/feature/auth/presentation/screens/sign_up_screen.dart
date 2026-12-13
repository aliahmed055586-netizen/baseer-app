import 'dart:ui' as ui;
import '../../../../core/config/app_config.dart';
import '../../../../core/widgets/admin_contact.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/di/injector.dart';
import '../../../../core/services/analytics_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/baseer_components.dart';
import '../../../../core/theme/baseer_graphics.dart';
import '../../../../core/widgets/accessible_control.dart';
import '../../../../data/repositories/auth_repository.dart';
import '../cubit/session_cubit.dart';
import '../cubit/sign_up_cubit.dart';
import '../../../onboarding/presentation/screens/onboarding_screens.dart';

class SignUpScreen extends StatelessWidget {
  const SignUpScreen({super.key});

  static const String route = '/SignUpScreen';
  static const String forgotRoute = '/ResetPassword';

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => SignUpCubit(),
      child: const _SignUpView(),
    );
  }
}

class _SignUpView extends StatefulWidget {
  const _SignUpView();

  @override
  State<_SignUpView> createState() => _SignUpViewState();
}

class _SignUpViewState extends State<_SignUpView> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();

  /// Presentation-only visibility flags for the two obscured fields; the
  /// password values themselves never leave the cubit's validators.
  bool _passwordVisible = false;
  bool _confirmVisible = false;

  @override
  void dispose() {
    _email.dispose();
    _username.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final cubit = context.read<SignUpCubit>();
    final session = context.read<SessionCubit>();
    if(cubit.state.submitting || session.state.busy)return;
    if (_formKey.currentState?.validate() != true) return;
    cubit.setSubmitting(true);
    getIt<AnalyticsService>().track(AnalyticsService.signUpButtonClicked);
    await session.register(
      email: cubit.state.email,
      password: cubit.state.password,
      username: cubit.state.username,
    );
    if (!mounted) return;
    final failure = session.state.failure;
    if(failure?.code=='confirmation'){
      await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(content:Text(failure!.message),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:Text('login'.tr()))]));
      if(mounted)Navigator.of(context).pushNamedAndRemoveUntil('/login',(_)=>false);
      return;
    }
    if (failure != null) {
      cubit.fail(failure);
    } else {
      cubit.succeed();
      // A fresh account goes through voice/language onboarding before the shell
      // (the boot gate only routes once, at startup).
      Navigator.of(context).pushNamedAndRemoveUntil(OnboardingFlowScreen.route, (r) => false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('sign_up'.tr())),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: BlocListener<SignUpCubit, SignUpState>(
            listenWhen: (a, b) => a.failure != b.failure,
            listener: (context, state) {
              if (state.failure != null) {
                ScaffoldMessenger.of(context)
                  ..clearSnackBars()
                  ..showSnackBar(SnackBar(content: Text(state.failure!.message)));
              }
            },
            child: ListView(
              padding: AppSpacing.screenPadding,
              children: [
                const SizedBox(height: AppSpacing.sm),
                const Center(child: BaseerEmblem(size: 108)),
                const SizedBox(height: AppSpacing.md),
                Text(
                  'welcome_scribeme'.tr(),
                  textAlign: TextAlign.center,
                  style: AppTypography.title.copyWith(color: AppColors.textHiOf(context)),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'signup_subtitle'.tr(),
                  textAlign: TextAlign.center,
                  style: AppTypography.body.copyWith(color: AppColors.textLowOf(context)),
                ),
                const SizedBox(height: AppSpacing.lg),
                BaseerCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextFormField(
                        controller: _email,
                        keyboardType: TextInputType.emailAddress,
                        textDirection: ui.TextDirection.ltr, textInputAction:TextInputAction.next, autocorrect:false,
                        style: AppTypography.body.copyWith(color: AppColors.textHiOf(context)),
                        decoration: InputDecoration(
                          labelText: 'email'.tr(),
                          prefixIcon: const Icon(Icons.alternate_email),
                        ),
                        validator: (value) {
                          context.read<SignUpCubit>().emailChanged(value ?? '');
                          final key = context.read<SignUpCubit>().validateEmail();
                          return key?.tr();
                        },
                        onChanged: context.read<SignUpCubit>().emailChanged,
                      ),
                      const SizedBox(height: AppSpacing.md),
                      TextFormField(
                        controller: _username,
                        style: AppTypography.body.copyWith(color: AppColors.textHiOf(context)),
                        decoration: InputDecoration(
                          labelText: 'username'.tr(),
                          prefixIcon: const Icon(Icons.person_outline),
                        ),
                        validator: (value) {
                          context.read<SignUpCubit>().usernameChanged(value ?? '');
                          final key = context.read<SignUpCubit>().validateUsername();
                          return key?.tr();
                        },
                        onChanged: context.read<SignUpCubit>().usernameChanged,
                      ),
                      const SizedBox(height: AppSpacing.md),
                      TextFormField(
                        controller: _password,
                        obscureText: !_passwordVisible,
                        style: AppTypography.body.copyWith(color: AppColors.textHiOf(context)),
                        decoration: InputDecoration(
                          labelText: 'password'.tr(),
                          prefixIcon: const Icon(Icons.lock_outline),
                          helperText: 'password_requirements'.tr(),
                          suffixIcon: AccessibleControl(
                            label:
                                _passwordVisible ? 'hide_password'.tr() : 'show_password'.tr(),
                            borderRadius: BorderRadius.circular(999),
                            onTap: () =>
                                setState(() => _passwordVisible = !_passwordVisible),
                            child: SizedBox(
                              width: 56,
                              height: 56,
                              child: Icon(
                                _passwordVisible
                                    ? Icons.visibility_off
                                    : Icons.visibility,
                                color: AppColors.textMidOf(context),
                                size: 24,
                              ),
                            ),
                          ),
                        ),
                        validator: (value) {
                          context.read<SignUpCubit>().passwordChanged(value ?? '');
                          final key = context.read<SignUpCubit>().validatePassword();
                          return key?.tr();
                        },
                        onChanged: context.read<SignUpCubit>().passwordChanged,
                      ),
                      const SizedBox(height: AppSpacing.md),
                      TextFormField(
                        controller: _confirm,
                        obscureText: !_confirmVisible,
                        style: AppTypography.body.copyWith(color: AppColors.textHiOf(context)),
                        decoration: InputDecoration(
                          labelText: 'confirm_password'.tr(),
                          prefixIcon: const Icon(Icons.lock_reset),
                          suffixIcon: AccessibleControl(
                            label: _confirmVisible
                                ? 'إخفاء تأكيد كلمة المرور'
                                : 'إظهار تأكيد كلمة المرور',
                            borderRadius: BorderRadius.circular(999),
                            onTap: () => setState(() => _confirmVisible = !_confirmVisible),
                            child: SizedBox(
                              width: 56,
                              height: 56,
                              child: Icon(
                                _confirmVisible
                                    ? Icons.visibility_off
                                    : Icons.visibility,
                                color: AppColors.textMidOf(context),
                                size: 24,
                              ),
                            ),
                          ),
                        ),
                        validator: (value) {
                          context.read<SignUpCubit>().confirmChanged(value ?? '');
                          final key = context.read<SignUpCubit>().validateConfirm();
                          return key?.tr();
                        },
                        onChanged: context.read<SignUpCubit>().confirmChanged,
                      ),
                      const SizedBox(height: AppSpacing.md),
                      BlocBuilder<SignUpCubit, SignUpState>(
                        buildWhen: (a, b) => a.acceptedTerms != b.acceptedTerms,
                        builder: (context, state) => AccessibleControl(
                          label: 'terms_acceptance'.tr(),
                          role: 'مربع اختيار',
                          toggled: state.acceptedTerms,
                          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                          onTap: () => context
                              .read<SignUpCubit>()
                              .termsChanged(!state.acceptedTerms),
                          child: ConstrainedBox(
                            constraints:
                                const BoxConstraints(minHeight: AppSpacing.touch),
                            child: Row(
                              children: [
                                IgnorePointer(
                                  child: Checkbox(
                                    value: state.acceptedTerms,
                                    onChanged: (v) => context
                                        .read<SignUpCubit>()
                                        .termsChanged(v ?? false),
                                  ),
                                ),
                                const SizedBox(width: AppSpacing.xs),
                                Expanded(
                                  child: Text(
                                    'terms_acceptance'.tr(),
                                    style: AppTypography.bodySmall
                                        .copyWith(color: AppColors.textMidOf(context)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      BlocBuilder<SignUpCubit, SignUpState>(
                        builder: (context, state) => BaseerPrimaryButton(
                          label: 'sign_up'.tr(),
                          loading: state.submitting,
                          onPressed: state.canSubmit ? _submit : null,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Wrap(
                  alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'already_have_account'.tr(),
                      style: AppTypography.bodySmall.copyWith(color: AppColors.textMidOf(context)),
                    ),
                    AccessibleControl(
                      label: 'login'.tr(),
                      borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                      onTap: () => Navigator.of(context).maybePop(),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: AppSpacing.touch),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                          child: Center(
                            child: Text(
                              'login'.tr(),
                              style: AppTypography.label.copyWith(color: AppColors.linkOf(context)),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Forgot-password flow: request link → confirmation screen.
class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key});

  static const String route = SignUpScreen.forgotRoute;

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _email = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _sending = false;
  bool _sent = false;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_formKey.currentState?.validate() != true) return;
    setState(() => _sending = true);
    getIt<AnalyticsService>().track(AnalyticsService.forgotPasswordSendClicked);
    final result = await getIt<AuthRepository>().forgotPassword(email: _email.text.trim());
    if (!mounted) return;
    result.fold(
      (failure) {
        setState(() => _sending = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(failure.message)));
      },
      (_) => setState(() {
        _sending = false;
        _sent = true;
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (AppConfig.accounts) {
      return Scaffold(
        appBar: AppBar(title: Text('forgot_password'.tr())),
        body: SafeArea(child: ListView(padding: const EdgeInsets.all(24),children:[
          Text('admin_account_notice'.tr()),
          const SizedBox(height: 20),
          const AdminContact(messageKey: 'admin_account_message'),
        ])),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text('forgot_password'.tr())),
      body: SafeArea(
        child: _sent
            ? Center(
                child: BaseerEmptyState(
                  icon: Icons.mark_email_read_outlined,
                  title: 'check_mail'.tr(),
                  message: 'email_instruction'.tr(namedArgs: {'email': _email.text.trim()}),
                  action: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      BaseerPrimaryButton(
                        label: 'done'.tr(),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      AccessibleControl(
                        label: 'resend'.tr(),
                        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                        onTap: _send,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: AppSpacing.touch),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                            child: Center(
                              child: Text(
                                'resend'.tr(),
                                style: AppTypography.label.copyWith(color: AppColors.linkOf(context)),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : Form(
                key: _formKey,
                child: ListView(
                  padding: AppSpacing.screenPadding,
                  children: [
                    const SizedBox(height: AppSpacing.lg),
                    const Center(child: BaseerEmblem(size: 108)),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      'forgot_password_subtitle'.tr(),
                      textAlign: TextAlign.center,
                      style: AppTypography.body.copyWith(color: AppColors.textMidOf(context)),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    TextFormField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                        textDirection: ui.TextDirection.ltr, textInputAction:TextInputAction.next, autocorrect:false,
                      decoration: InputDecoration(
                        labelText: 'email'.tr(),
                        prefixIcon: const Icon(Icons.alternate_email),
                      ),
                      validator: (value) {
                        final v = (value ?? '').trim();
                        if (v.isEmpty) return 'email_empty'.tr();
                        if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v)) {
                          return 'invalid_email'.tr();
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    BaseerPrimaryButton(
                      label: 'send'.tr(),
                      loading: _sending,
                      onPressed: _send,
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

/// Reached when the refresh-token ladder is exhausted while the app is open.
class SessionRecoveryScreen extends StatelessWidget {
  const SessionRecoveryScreen({super.key});

  static const String route = '/sessionRecovery';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(
                child: BaseerIconBadge(
                  icon: Icons.sync_problem,
                  color: AppColors.amber,
                  size: 96,
                  iconSize: 44,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                'session_reconnect_title'.tr(),
                textAlign: TextAlign.center,
                style: AppTypography.title.copyWith(color: AppColors.textHiOf(context)),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'session_reconnect_message'.tr(),
                textAlign: TextAlign.center,
                style: AppTypography.body.copyWith(color: AppColors.textMidOf(context)),
              ),
              const SizedBox(height: AppSpacing.lg),
              BaseerPrimaryButton(
                label: 'session_reconnect_go_to_login'.tr(),
                tone: BaseerButtonTone.quiet,
                onPressed: () {
                  context.read<SessionCubit>().clearExpiry();
                  Navigator.of(context).pushNamedAndRemoveUntil('/login', (r) => false);
                },
              ),
              const SizedBox(height: AppSpacing.xs),
              AccessibleControl(
                label: 'session_reconnect_contact_us'.tr(),
                borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                onTap: () => Navigator.of(context).pushNamed('/contactUs'),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: AppSpacing.touch),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                    child: Center(
                      child: Text(
                        'session_reconnect_contact_us'.tr(),
                        style: AppTypography.label.copyWith(color: AppColors.linkOf(context)),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Lightweight import guard so this file's public API stays a single screen trio.
const String kForgotPasswordRoute = SignUpScreen.forgotRoute;
const String kSignUpRoute = SignUpScreen.route;
