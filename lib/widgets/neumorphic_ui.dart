import 'package:flutter/material.dart';

const Color kNeuBackground = Color(0xFFEFEEEE);

/// Palette extracted from the provided image (Light Blue, Mint Green, Light Yellow, Light Pink, Light Purple)
class Palette {
  static const Color blue = Color(0xFFB3E5FC);
  static const Color green = Color(0xFFC8E6C9);
  static const Color yellow = Color(0xFFFFF9C4);
  static const Color pink = Color(0xFFF8BBD0);
  static const Color purple = Color(0xFFE1BEE7);

  // Darker variants for icons, text, and shadows
  static const Color blueDark = Color(0xFF0277BD);
  static const Color greenDark = Color(0xFF2E7D32);
  static const Color yellowDark = Color(0xFFF57F17);
  static const Color pinkDark = Color(0xFFC2185B);
  static const Color purpleDark = Color(0xFF7B1FA2);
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
    final darkShadow = _darken(baseColor, 0.15);
    final lightShadow = _lighten(baseColor, 0.6).withValues(alpha: 0.8);

    return Container(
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
                  offset: const Offset(4, 4),
                  blurRadius: 8,
                  spreadRadius: -2,
                ),
                BoxShadow(
                  color: lightShadow,
                  offset: const Offset(-4, -4),
                  blurRadius: 8,
                  spreadRadius: -2,
                ),
              ]
            : [
                BoxShadow(
                  color: darkShadow,
                  offset: const Offset(6, 6),
                  blurRadius: 12,
                  spreadRadius: 0,
                ),
                BoxShadow(
                  color: lightShadow,
                  offset: const Offset(-6, -6),
                  blurRadius: 12,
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

  const NeuButton({
    super.key,
    required this.child,
    required this.onPressed,
    this.padding = const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
    this.borderRadius = 16.0,
    this.color,
  });

  @override
  State<NeuButton> createState() => _NeuButtonState();
}

class _NeuButtonState extends State<NeuButton> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => setState(() => _isPressed = true),
      onTapUp: (_) {
        setState(() => _isPressed = false);
        widget.onPressed?.call();
      },
      onTapCancel: () => setState(() => _isPressed = false),
      child: NeuContainer(
        pressed: _isPressed,
        borderRadius: widget.borderRadius,
        padding: widget.padding,
        color: widget.color,
        child: DefaultTextStyle.merge(
          style: TextStyle(
            color: widget.onPressed == null ? Colors.grey : Colors.black87,
            fontWeight: FontWeight.bold,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

class NeuTextField extends StatelessWidget {
  final TextEditingController? controller;
  final String? hintText;
  final Widget? prefixIcon;
  final String? Function(String?)? validator;
  final TextInputType? keyboardType;
  final bool autocorrect;
  final Color? color;

  const NeuTextField({
    super.key,
    this.controller,
    this.hintText,
    this.prefixIcon,
    this.validator,
    this.keyboardType,
    this.autocorrect = true,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return NeuContainer(
      pressed: true,
      color: color,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: TextFormField(
        controller: controller,
        validator: validator,
        keyboardType: keyboardType,
        autocorrect: autocorrect,
        style: const TextStyle(color: Colors.black54),
        decoration: InputDecoration(
          border: InputBorder.none,
          hintText: hintText,
          hintStyle: const TextStyle(color: Colors.black38),
          prefixIcon: prefixIcon,
        ),
      ),
    );
  }
}