/// mimamo アプリ共通フォームウィジェット。
///
/// ログイン画面・登録画面など認証系の画面で共通利用する。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'mimamo_colors.dart';

// ---------------------------------------------------------------------------
// MimamoTextField（入力フィールド）
// ---------------------------------------------------------------------------

/// mimamo デザインに合わせた入力フィールドウィジェット。
class MimamoTextField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String hint;
  final IconData icon;
  final String? errorText;
  final String? helperText;
  final bool obscureText;
  final bool enabled;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final Widget? suffix;
  final void Function(String)? onSubmitted;
  final TextInputAction? textInputAction;
  final bool autocorrect;

  const MimamoTextField({
    super.key,
    required this.controller,
    required this.label,
    required this.hint,
    required this.icon,
    this.errorText,
    this.helperText,
    this.obscureText = false,
    this.enabled = true,
    this.keyboardType,
    this.inputFormatters,
    this.suffix,
    this.onSubmitted,
    this.textInputAction,
    this.autocorrect = true,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        hintStyle: const TextStyle(
            color: MimamoColors.textDisabled, fontSize: 14),
        labelStyle: const TextStyle(color: MimamoColors.textSecondary),
        prefixIcon: Icon(icon, color: MimamoColors.textSecondary, size: 20),
        suffixIcon: suffix,
        errorText: errorText,
        helperText: helperText,
        errorMaxLines: 2,
        filled: true,
        fillColor: MimamoColors.surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: MimamoColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: MimamoColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: MimamoColors.primary, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: MimamoColors.alertDanger),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: MimamoColors.alertDanger, width: 2),
        ),
      ),
      obscureText: obscureText,
      enabled: enabled,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      onSubmitted: onSubmitted,
      textInputAction: textInputAction,
      autocorrect: autocorrect,
    );
  }
}

// ---------------------------------------------------------------------------
// MimamoSubmitButton（送信ボタン）
// ---------------------------------------------------------------------------

/// mimamo デザインに合わせた送信ボタン。
class MimamoSubmitButton extends StatelessWidget {
  final String label;
  final bool isLoading;
  final VoidCallback onPressed;

  const MimamoSubmitButton({
    super.key,
    required this.label,
    required this.isLoading,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: isLoading ? null : onPressed,
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 16),
      ),
      child: isLoading
          ? const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                  strokeWidth: 2.5, color: Colors.white),
            )
          : Text(label,
              style: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.bold)),
    );
  }
}
