import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../models/router_capabilities.dart';

class AppCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Gradient? gradient;
  final Color? borderColor;

  const AppCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.gradient,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final defaultBg = isDark ? AppTheme.darkCard : AppTheme.lightCard;
    final defaultBorder = isDark ? AppTheme.darkBorder : AppTheme.lightBorder;

    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
      side: BorderSide(color: borderColor ?? defaultBorder, width: 1),
    );

    if (gradient != null) {
      final content = Ink(
        decoration: BoxDecoration(
          gradient: gradient,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: borderColor ?? defaultBorder, width: 1),
        ),
        child: Padding(padding: padding, child: child),
      );
      return Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: onTap == null
            ? content
            : InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(20),
                child: content,
              ),
      );
    }

    return Material(
      color: defaultBg,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? Padding(padding: padding, child: child)
          : InkWell(
              onTap: onTap,
              child: Padding(padding: padding, child: child),
            ),
    );
  }
}

class StatusPill extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;

  const StatusPill({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class CapabilityBadge extends StatelessWidget {
  final FeatureSupport support;
  final bool isArabic;

  const CapabilityBadge({
    super.key,
    required this.support,
    required this.isArabic,
  });

  @override
  Widget build(BuildContext context) {
    switch (support) {
      case FeatureSupport.native:
        return StatusPill(
          label: isArabic ? 'مدعوم مباشرة' : 'Native',
          color: AppTheme.successGreen,
          icon: Icons.verified_rounded,
        );
      case FeatureSupport.viaTelnet:
        return StatusPill(
          label: isArabic ? 'عبر Telnet' : 'Via Telnet',
          color: AppTheme.infoBlue,
          icon: Icons.terminal_rounded,
        );
      case FeatureSupport.unsupported:
        return StatusPill(
          label: isArabic ? 'يتطلب Telnet / سوفتوير' : 'Needs Telnet / FW',
          color: AppTheme.warningAmber,
          icon: Icons.info_outline_rounded,
        );
    }
  }
}

class SectionHeader extends StatelessWidget {
  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;

  const SectionHeader({
    super.key,
    required this.title,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10, top: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                actionLabel!,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              ),
            ),
        ],
      ),
    );
  }
}

IconData deviceIconFromKey(String key) {
  switch (key) {
    case 'laptop':
      return Icons.laptop_mac_rounded;
    case 'tv':
      return Icons.tv_rounded;
    case 'game':
      return Icons.sports_esports_rounded;
    case 'tablet':
      return Icons.tablet_mac_rounded;
    case 'iot':
      return Icons.sensors_rounded;
    case 'person':
      return Icons.person_rounded;
    default:
      return Icons.smartphone_rounded;
  }
}
