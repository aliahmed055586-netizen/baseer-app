import 'dart:ui' as ui;
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/widgets/room_demo.dart';
import '../../../../core/di/injector.dart';
import '../../../../core/services/analytics_service.dart';
import '../../../../core/storage/secure_storage_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/baseer_components.dart';

import '../../../../core/widgets/accessible_control.dart';
import '../cubit/login_cubit.dart';
import '../cubit/session_cubit.dart';
import '../../../shell/presentation/screens/nav_bar_screen.dart';
import 'sign_up_screen.dart';

class LoginScreen extends StatelessWidget {
  const LoginScreen({super.key});

  static const String route = '/login';

  @override
  Widget build(BuildContext context) {
    return BlocProvider(create: (_) => LoginCubit(), child: const _LoginView());
  }
}

class _LoginView extends StatefulWidget {
  const _LoginView();

  @override
  State<_LoginView> createState() => _LoginViewState();
}

class _LoginViewState extends State<_LoginView> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _prefilled = false;

  @override
  void initState() {
    super.initState();
    _prefill();
  }

  Future<void> _prefill() async {
    final secure = getIt<SecureStorageService>();
    final email = await secure.cachedEmail;

    if (!mounted || email == null || email.isEmpty) return;
    setState(() {
      _emailController.text = email;

      _prefilled = true;
    });
    context.read<LoginCubit>().emailChanged(email);
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final cubit = context.read<LoginCubit>();
    final session = context.read<SessionCubit>();
    if (cubit.state.submitting || session.state.busy) return;
    if (_formKey.currentState?.validate() != true) return;
    cubit.setSubmitting(true);
    getIt<AnalyticsService>().track(AnalyticsService.loginButtonClicked);
    await session.login(
      email: cubit.state.email,
      password: cubit.state.password,
      remember: cubit.state.remember,
    );
    if (!mounted) return;
    final failure = session.state.failure;
    if (failure != null) {
      cubit.fail(failure);
    } else {
      cubit.succeed();
      // The boot gate only routes once, at startup. Without this the session
      // becomes authenticated but the login screen stays on top.
      Navigator.of(
        context,
      ).pushNamedAndRemoveUntil(NavBarScreen.route, (r) => false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: BlocListener<LoginCubit, LoginState>(
          listenWhen: (a, b) => a.failure != b.failure,
          listener: (context, state) {
            if (state.failure != null) {
              ScaffoldMessenger.of(context)
                ..clearSnackBars()
                ..showSnackBar(SnackBar(content: Text(state.failure!.message)));
            }
          },
          child: Form(
            key: _formKey,
            child: ListView(
              padding: AppSpacing.screenPadding,
              children: [
                const SizedBox(height: AppSpacing.md),
                Center(child: ClipRRect(
                  borderRadius: BorderRadius.circular(32),
                  child: Image.asset('assets/images/sight.jpg', width: 420,
                    height: 168, fit: BoxFit.cover, excludeFromSemantics: true),
                )),
                const SizedBox(height: AppSpacing.md),
                Text(
                  AppConfig.plusPreview ? AppConfig.previewTitle : 'welcome_scribeme'.tr(),
                  textAlign: TextAlign.center,
                  style: AppTypography.display.copyWith(
                    color: AppColors.textHiOf(context),
                  ),
                ),
                if (AppConfig.plusPreview) const RoomDemoButton(),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'login_continue'.tr(),
                  textAlign: TextAlign.center,
                  style: AppTypography.body.copyWith(
                    color: AppColors.textLowOf(context),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                BaseerCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextFormField(
                        controller: _emailController,
                        keyboardType: TextInputType.emailAddress,
                        textDirection: ui.TextDirection.ltr,
                        textInputAction: TextInputAction.next,
                        autocorrect: false,
                        autofillHints: const [AutofillHints.email],
                        style: AppTypography.body.copyWith(
                          color: AppColors.textHiOf(context),
                        ),
                        decoration: InputDecoration(
                          labelText: 'email'.tr(),
                          prefixIcon: const Icon(Icons.alternate_email),
                        ),
                        validator: (value) {
                          context.read<LoginCubit>().emailChanged(value ?? '');
                          final key = context
                              .read<LoginCubit>()
                              .validateEmail();
                          return key?.tr();
                        },
                        onChanged: context.read<LoginCubit>().emailChanged,
                      ),
                      const SizedBox(height: AppSpacing.md),
                      BlocBuilder<LoginCubit, LoginState>(
                        buildWhen: (a, b) =>
                            a.passwordVisible != b.passwordVisible,
                        builder: (context, state) => TextFormField(
                          controller: _passwordController,
                          obscureText: !state.passwordVisible,
                          autofillHints: const [AutofillHints.password],
                          style: AppTypography.body.copyWith(
                            color: AppColors.textHiOf(context),
                          ),
                          decoration: InputDecoration(
                            labelText: 'password'.tr(),
                            prefixIcon: const Icon(Icons.lock_outline),
                            suffixIcon: AccessibleControl(
                              label: state.passwordVisible
                                  ? 'hide_password'.tr()
                                  : 'show_password'.tr(),
                              borderRadius: BorderRadius.circular(999),
                              onTap: () => context
                                  .read<LoginCubit>()
                                  .togglePasswordVisibility(),
                              child: SizedBox(
                                width: 56,
                                height: 56,
                                child: Icon(
                                  state.passwordVisible
                                      ? Icons.visibility_off
                                      : Icons.visibility,
                                  color: AppColors.textMidOf(context),
                                  size: 24,
                                ),
                              ),
                            ),
                          ),
                          validator: (value) {
                            context.read<LoginCubit>().passwordChanged(
                              value ?? '',
                            );
                            final key = context
                                .read<LoginCubit>()
                                .validatePassword();
                            return key?.tr();
                          },
                          onChanged: context.read<LoginCubit>().passwordChanged,
                          onFieldSubmitted: (_) => _submit(),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      BlocBuilder<LoginCubit, LoginState>(
                        buildWhen: (a, b) => a.remember != b.remember,
                        builder: (context, state) => Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              controlAffinity: ListTileControlAffinity.leading,
                              title: Text('remember_password'.tr()),
                              value: state.remember,
                              onChanged: (value) => context
                                  .read<LoginCubit>()
                                  .rememberChanged(value ?? false),
                            ),
                            AccessibleControl(
                              label: 'forgot_password'.tr(),
                              borderRadius: BorderRadius.circular(
                                AppSpacing.radiusSm,
                              ),
                              onTap: () {
                                getIt<AnalyticsService>().track(
                                  AnalyticsService.forgotPasswordLinkClicked,
                                );
                                Navigator.of(
                                  context,
                                ).pushNamed(SignUpScreen.forgotRoute);
                              },
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: AppSpacing.touch,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: AppSpacing.sm,
                                  ),
                                  child: Center(
                                    child: Text(
                                      'forgot_password'.tr(),
                                      style: AppTypography.label.copyWith(
                                        color: AppColors.linkOf(context),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      BlocBuilder<LoginCubit, LoginState>(
                        builder: (context, state) => BaseerPrimaryButton(
                          label: 'login'.tr(),
                          loading: state.submitting,
                          onPressed: state.canSubmit ? _submit : null,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'no_account'.tr(),
                      style: AppTypography.bodySmall.copyWith(
                        color: AppColors.textMidOf(context),
                      ),
                    ),
                    AccessibleControl(
                      label: 'signup'.tr(),
                      borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                      onTap: () =>
                          Navigator.of(context).pushNamed(SignUpScreen.route),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: AppSpacing.touch,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                          ),
                          child: Center(
                            child: Text(
                              'signup'.tr(),
                              style: AppTypography.label.copyWith(
                                color: AppColors.linkOf(context),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (_prefilled) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    'remember_me_prefilled_note'.tr(),
                    textAlign: TextAlign.center,
                    style: AppTypography.bodySmall.copyWith(
                      color: AppColors.textLowOf(context),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
