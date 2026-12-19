import 'dart:async';
import 'package:flutter/material.dart';

import '../di/injector.dart';
import '../services/voice_ui_service.dart';

/// Wraps a control so touching it speaks its name, role and state.
///
/// The wrapper adds the `Semantics` a screen reader needs *and* the spoken
/// feedback a blind user needs before the action runs, so a control cannot end up
/// with one and not the other.
/// The speech service, preferring the static handle (set by the service's own
/// constructor) and falling back to DI.
///
/// Null instead of throwing: a widget must never crash the screen it lives on just
/// because the container is not up yet — which is also what lets these widgets run
/// in a plain widget test.
VoiceUiService? voiceService() {
  final direct = VoiceUiService.current;
  if (direct != null) return direct;
  try {
    return getIt<VoiceUiService>();
  } on Object catch (_) {
    return null;
  }
}

class AccessibleControl extends StatelessWidget {
  const AccessibleControl({
    super.key,
    required this.label,
    required this.child,
    this.role = 'زر',
    this.hint,
    this.toggled,
    this.selected,
    this.enabled = true,
    this.speak = true,
    this.onTap,
    this.borderRadius,
  });

  final String label;
  final String role;
  final String? hint;
  final bool? toggled;
  final bool? selected;
  final bool enabled;

  /// False for controls whose own handler announces something more specific.
  final bool speak;
  final VoidCallback? onTap;
  final BorderRadius? borderRadius;
  final Widget child;

  void _activate() {
    if (!enabled || onTap == null) return;
    if (speak) {
      unawaited(
        voiceService()?.announceControl(
          label,
          role: role,
          toggled: toggled,
          selected: selected,
        ),
      );
    }
    onTap!();
  }

  @override
  Widget build(BuildContext context) {
    final action = enabled && onTap != null ? _activate : null;
    final checkbox = role == 'مربع اختيار';
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: label,
      hint: hint,
      button: toggled == null,
      checked: checkbox ? toggled : null,
      toggled: checkbox ? null : toggled,
      selected: selected,
      enabled: action != null,
      onTap: action,
      child: InkWell(
        onTap: action,
        borderRadius: borderRadius ?? BorderRadius.circular(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: child,
        ),
      ),
    );
  }
}

/// A switch that says its own state when toggled.
///
/// `SwitchListTile`'s value changes silently, which leaves a blind user unsure
/// whether the tap registered.
class AccessibleSwitchTile extends StatelessWidget {
  const AccessibleSwitchTile({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.leading,
    this.contentPadding = EdgeInsets.zero,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget? leading;
  final EdgeInsetsGeometry contentPadding;

  @override
  Widget build(BuildContext context) => SwitchListTile(
    contentPadding: contentPadding,
    value: value,
    secondary: leading,
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle!),
    onChanged: onChanged == null
        ? null
        : (next) {
            voiceService()?.announceControl(
              title,
              role: 'مفتاح',
              toggled: next,
            );
            onChanged!(next);
          },
  );
}

/// A text field that reads its label when focused.
class AccessibleTextField extends StatefulWidget {
  const AccessibleTextField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.keyboardType,
    this.obscure = false,
    this.textInputAction,
    this.onSubmitted,
    this.validation,
    this.required = false,
    this.validator,
    this.onChanged,
    this.autofillHints,
    this.prefixIcon,
    this.suffix,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final TextInputType? keyboardType;
  final bool obscure;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;

  /// A static error string. Use [validator] when the message depends on the value.
  final String? validation;
  final bool required;

  /// Form-level validation — what a login or sign-up form actually needs. Without
  /// it this field could not replace a `TextFormField`, which is why forms had to
  /// keep the raw widget.
  final FormFieldValidator<String>? validator;
  final ValueChanged<String>? onChanged;
  final Iterable<String>? autofillHints;
  final Widget? prefixIcon;
  final Widget? suffix;

  @override
  State<AccessibleTextField> createState() => _AccessibleTextFieldState();
}

class _AccessibleTextFieldState extends State<AccessibleTextField> {
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (_focus.hasFocus) {
        voiceService()?.announceControl(
          widget.label,
          role: 'حقل إدخال',
          enabled: true,
        );
      }
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  InputDecoration _decoration(String? error) => InputDecoration(
    labelText: widget.required ? '${widget.label} *' : widget.label,
    hintText: widget.hint,
    errorText: widget.validation ?? error,
    prefixIcon: widget.prefixIcon,
    suffixIcon: widget.suffix,
  );

  @override
  Widget build(BuildContext context) {
    // A form field only when a validator is supplied: an always-FormField would
    // add autovalidate behaviour callers did not ask for.
    if (widget.validator != null) {
      return TextFormField(
        controller: widget.controller,
        focusNode: _focus,
        obscureText: widget.obscure,
        keyboardType: widget.keyboardType,
        textInputAction: widget.textInputAction,
        autofillHints: widget.autofillHints,
        onChanged: widget.onChanged,
        onFieldSubmitted: widget.onSubmitted,
        validator: widget.validator,
        decoration: _decoration(null),
      );
    }
    return TextField(
      controller: widget.controller,
      focusNode: _focus,
      obscureText: widget.obscure,
      keyboardType: widget.keyboardType,
      textInputAction: widget.textInputAction,
      autofillHints: widget.autofillHints,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      decoration: _decoration(null),
    );
  }
}

/// Global listening indicator for the shell: the user must always be able to
/// tell whether the app is listening, and to switch it off.
class VoiceListeningIndicator extends StatelessWidget {
  const VoiceListeningIndicator({
    super.key,
    required this.listening,
    required this.onToggle,
    this.available = true,
  });

  final bool listening;
  final VoidCallback onToggle;
  final bool available;

  @override
  Widget build(BuildContext context) {
    final label = !available
        ? 'الاستماع غير متاح على هذا الجهاز'
        : listening
        ? 'الاستماع الدائم يعمل'
        : 'الاستماع الدائم متوقف';
    return Semantics(
      button: true,
      toggled: listening,
      label: label,
      hint: 'انقر مرتين لتبديل الاستماع الدائم',
      child: IconButton(
        tooltip: label,
        onPressed: onToggle,
        icon: Icon(
          !available
              ? Icons.mic_off_outlined
              : listening
              ? Icons.graphic_eq
              : Icons.mic_none,
        ),
      ),
    );
  }
}
