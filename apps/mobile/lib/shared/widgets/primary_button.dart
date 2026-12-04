import 'package:flutter/material.dart';

/// Accessible primary/secondary action button honoring minimum touch targets.
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.isSecondary = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isSecondary;

  @override
  Widget build(BuildContext context) {
    final content = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 8)],
        Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
      ],
    );

    return Semantics(
      button: true,
      label: label,
      child: isSecondary
          ? OutlinedButton(onPressed: onPressed, child: content)
          : FilledButton(onPressed: onPressed, child: content),
    );
  }
}
