import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class ShowNavigationCards extends StatelessWidget {
  const ShowNavigationCards({
    super.key,
    required this.cards,
    this.maxWidth = 1160,
  });

  final List<ShowNavigationCard> cards;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.pageBackgroundDeep,
      child: AppTheme.surfaceTextScope(
        context,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  const gap = AppSpacing.sm;
                  final width = constraints.maxWidth;
                  final scaledLabel = MediaQuery.textScalerOf(
                    context,
                  ).scale(13);
                  final maxColumns = width >= 850 && scaledLabel <= 19
                      ? 6
                      : width < 290 || scaledLabel > 19
                      ? 2
                      : 3;
                  final columns = cards.length.clamp(1, maxColumns);
                  final cardWidth = (width - (columns - 1) * gap) / columns;
                  return SizedBox(
                    width: width,
                    child: Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (final card in cards)
                          SizedBox(width: cardWidth, child: card),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ShowNavigationCard extends StatelessWidget {
  const ShowNavigationCard({
    super.key,
    required this.label,
    required this.icon,
    required this.accent,
    required this.selected,
    required this.onPressed,
    this.compact = false,
  });

  final String label;
  final IconData icon;
  final Color accent;
  final bool selected;
  final VoidCallback? onPressed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final fill = selected ? AppColors.warningBg : AppColors.surface;
    final border = selected ? AppColors.gold : fill;
    return Semantics(
      selected: selected,
      child: TextButton(
        onPressed: onPressed,
        style:
            TextButton.styleFrom(
              padding: EdgeInsets.symmetric(
                horizontal: AppSpacing.xs,
                vertical: compact ? AppSpacing.xs : AppSpacing.sm,
              ),
              minimumSize: Size(0, compact ? 64 : 80),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: AppColors.text,
              disabledForegroundColor: AppColors.muted,
              backgroundColor: fill,
              disabledBackgroundColor: fill,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
            ).copyWith(
              side: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.focused)
                    ? const BorderSide(
                        color: AppColors.secondaryButton,
                        width: 3,
                      )
                    : BorderSide(color: border, width: 2),
              ),
            ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ShowNavigationIcon(
              icon: icon,
              accent: selected ? AppColors.gold : accent,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                height: 1.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ShowNavigationIcon extends StatelessWidget {
  const ShowNavigationIcon({
    super.key,
    required this.icon,
    required this.accent,
  });

  final IconData icon;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: accent,
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Icon(icon, size: 19),
      ),
    );
  }
}
