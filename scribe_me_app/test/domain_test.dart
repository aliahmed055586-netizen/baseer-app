import 'package:flutter_test/flutter_test.dart';
import 'package:scribe_me_app/core/models/plan_model.dart';
import 'package:scribe_me_app/core/utils/validators.dart';
import 'package:scribe_me_app/feature/auth/presentation/cubit/login_cubit.dart';
import 'package:scribe_me_app/feature/auth/presentation/cubit/sign_up_cubit.dart';

void main() {
  group('Validators', () {
    test('email accepts real addresses and rejects malformed ones', () {
      expect(Validators.email('someone@example.com'), isNull);
      expect(Validators.email(''), 'email_empty');
      expect(Validators.email('someone@example'), 'invalid_email');
      expect(Validators.email('someone.example.com'), 'invalid_email');
    });

    test('age is bounded', () {
      expect(Validators.age('34'), isNull);
      expect(Validators.age('2'), 'age_range_error');
      expect(Validators.age('999'), 'age_range_error');
      expect(Validators.age('abc'), 'age_range_error');
    });

    test('video links must be http(s)', () {
      expect(Validators.url('https://example.com/v.mp4'), isNull);
      expect(Validators.url('http://example.com/v.mp4'), isNull);
      expect(Validators.url('ftp://example.com/v.mp4'), 'invalid_video_link');
      expect(Validators.url(''), 'invalid_video_link');
    });
  });

  group('LoginCubit', () {
    test('submit is blocked until the form is plausible', () {
      final cubit = LoginCubit();
      expect(cubit.state.canSubmit, isFalse);
      cubit.emailChanged('a@b.co');
      cubit.passwordChanged('short');
      expect(cubit.state.canSubmit, isFalse);
      cubit.passwordChanged('longenough');
      expect(cubit.state.canSubmit, isTrue);
      cubit.setSubmitting(true);
      expect(cubit.state.canSubmit, isFalse, reason: 'double submit must be blocked');
    });
  });

  group('SignUpCubit', () {
    test('password rules mirror the study: length, letters and digits, no spaces', () {
      final cubit = SignUpCubit();
      cubit.passwordChanged('abcdefgh');
      expect(cubit.validatePassword(), 'password_must_contain_letters_numbers');
      cubit.passwordChanged('abcdefg1');
      expect(cubit.validatePassword(), isNull);
      cubit.passwordChanged('abc defg1');
      expect(cubit.validatePassword(), 'password_no_spaces');
      cubit.passwordChanged('abc1');
      expect(cubit.validatePassword(), 'password_min_length');
    });

    test('confirmation must match', () {
      final cubit = SignUpCubit();
      cubit.passwordChanged('abcdefg1');
      cubit.confirmChanged('abcdefg2');
      expect(cubit.validateConfirm(), 'not_match');
      cubit.confirmChanged('abcdefg1');
      expect(cubit.validateConfirm(), isNull);
    });
  });

  group('PlanModel', () {
    test('tier caps match the published product structure', () {
      expect(PlanModel.byType(PlanType.free).filesPerMonth, 25);
      expect(PlanModel.byType(PlanType.premiumMonthly).filesPerMonth, 50);
      expect(PlanModel.byType(PlanType.premiumMonthly).liveAssistMinutes, 300);
      expect(PlanModel.byType(PlanType.maxYearly).filesPerMonth, 100);
      expect(PlanModel.byType(PlanType.maxYearly).liveAssistMinutes, 600);
      expect(PlanModel.byType(PlanType.free).type.isSubscribed, isFalse);
      expect(PlanModel.byType(PlanType.maxMonthly).type.isMax, isTrue);
    });

    test('round-trips through JSON', () {
      final plan = PlanModel.byType(PlanType.premiumYearly);
      final restored = PlanModel.fromJson(plan.toJson());
      expect(restored.type, plan.type);
      expect(restored.filesPerMonth, plan.filesPerMonth);
      expect(restored.liveAssistMinutes, plan.liveAssistMinutes);
    });
  });
}
