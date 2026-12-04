import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const Color kNeuBackground = Color(0xFFEFEEEE);

/// Soft pastel neumorphic palette with high-contrast semantic dark accents.
class Palette {
  static const Color blue = Color(0xFFB3E5FC);
  static const Color green = Color(0xFFC8E6C9);
  static const Color yellow = Color(0xFFFFF9C4);
  static const Color pink = Color(0xFFF8BBD0);
  static const Color purple = Color(0xFFE1BEE7);

  // Darker variants for icons, text, and accessible contrast
  static const Color blueDark = Color(0xFF0277BD);
  static const Color greenDark = Color(0xFF2E7D32);
  static const Color yellowDark = Color(0xFFE65100);
  static const Color pinkDark = Color(0xFFC2185B);
  static const Color purpleDark = Color(0xFF7B1FA2);

  // Clean ink text tokens
  static const Color ink = Color(0xFF2B2D38);
  static const Color inkMuted = Color(0xFF6B7080);
}

Color _darken(Color c, [double amount = 0.1]) {
  final a = (c.a * 255.0).round().clamp(0, 255);
  final r = (c.r * 255.0 * (1 - amount)).round().clamp(0, 255);
  final g = (c.g * 255.0 * (1 - amount)).round().clamp(0, 255);
  final b = (c.b * 255.0 * (1 - amount)).round().clamp(0, 255);
  return Color.fromARGB(a, r, g, b);
}

Color _lighten(Color c, [double amount = 0.4]) {
  final a = (c.a * 255.0).round().clamp(0, 255);
  final r = (c.r * 255.0 + (255 - c.r * 255.0) * amount).round().clamp(0, 255);
  final g = (c.g * 255.0 + (255 - c.g * 255.0) * amount).round().clamp(0, 255);
  final b = (c.b * 255.0 + (255 - c.b * 255.0) * amount).round().clamp(0, 255);
  return Color.fromARGB(a, r, g, b);
}

class NeuContainer extends StatelessWidget {
  final Widget child;
  final EdgeInsets? padding;
  final EdgeInsets? margin;
  final double borderRadius;
  final bool pressed;
  final Color? color;
  final double? width;
  final double? height;

  const NeuContainer({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.borderRadius = 16.0,
    this.pressed = false,
    this.color,
    this.width,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    final baseColor = color ?? kNeuBackground;
    final darkShadow = _darken(baseColor, 0.14);
    final lightShadow = _lighten(baseColor, 0.65).withValues(alpha: 0.85);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 100),
      width: width,
      height: height,
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: baseColor,
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: pressed
            ? [
                BoxShadow(
                  color: darkShadow,
                  offset: const Offset(3, 3),
                  blurRadius: 6,
                  spreadRadius: -2,
                ),
                BoxShadow(
                  color: lightShadow,
                  offset: const Offset(-3, -3),
                  blurRadius: 6,
                  spreadRadius: -2,
                ),
              ]
            : [
                BoxShadow(
                  color: darkShadow,
                  offset: const Offset(5, 5),
                  blurRadius: 11,
                  spreadRadius: 0,
                ),
                BoxShadow(
                  color: lightShadow,
                  offset: const Offset(-5, -5),
                  blurRadius: 11,
                  spreadRadius: 0,
                ),
              ],
      ),
      child: child,
    );
  }
}

class NeuButton extends StatefulWidget {
  final Widget child;
  final VoidCallback? onPressed;
  final EdgeInsets? padding;
  final double borderRadius;
  final Color? color;
  final bool haptic;

  const NeuButton({
    super.key,
    required this.child,
    required this.onPressed,
    this.padding = const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
    this.borderRadius = 16.0,
    this.color,
    this.haptic = true,
  });

  @override
  State<NeuButton> createState() => _NeuButtonState();
}

class _NeuButtonState extends State<NeuButton> {
  bool _isPressed = false;

  bool get _enabled => widget.onPressed != null;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: _enabled ? (_) => setState(() => _isPressed = true) : null,
      onTapUp: _enabled
          ? (_) {
              setState(() => _isPressed = false);
              if (widget.haptic) {
                HapticFeedback.lightImpact();
              }
              widget.onPressed?.call();
            }
          : null,
      onTapCancel: _enabled ? () => setState(() => _isPressed = false) : null,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 140),
        opacity: _enabled ? 1.0 : 0.55,
        child: NeuContainer(
          pressed: _enabled && _isPressed,
          borderRadius: widget.borderRadius,
          padding: widget.padding,
          color: widget.color,
          child: DefaultTextStyle.merge(
            style: TextStyle(
              color: _enabled ? Palette.ink : Palette.inkMuted,
              fontWeight: FontWeight.bold,
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class NeuTextField extends StatelessWidget {
  final TextEditingController? controller;
  final String? hintText;
  final Widget? prefixIcon;
  final Widget? suffixIcon;
  final String? Function(String?)? validator;
  final ValueChanged<String>? onChanged;
  final TextInputType? keyboardType;
  final bool autocorrect;
  final Color? color;
  final int? maxLines;
  final int? minLines;
  final bool enabled;

  const NeuTextField({
    super.key,
    this.controller,
    this.hintText,
    this.prefixIcon,
    this.suffixIcon,
    this.validator,
    this.onChanged,
    this.keyboardType,
    this.autocorrect = true,
    this.color,
    this.maxLines = 1,
    this.minLines,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return NeuContainer(
      pressed: true,
      color: color,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: TextFormField(
        controller: controller,
        validator: validator,
        onChanged: onChanged,
        keyboardType: keyboardType,
        autocorrect: autocorrect,
        enabled: enabled,
        maxLines: maxLines,
        minLines: minLines,
        style: const TextStyle(color: Palette.ink, fontWeight: FontWeight.w500),
        decoration: InputDecoration(
          border: InputBorder.none,
          hintText: hintText,
          hintStyle: const TextStyle(color: Colors.black38),
          prefixIcon: prefixIcon,
          suffixIcon: suffixIcon,
        ),
      ),
    );
  }
}
