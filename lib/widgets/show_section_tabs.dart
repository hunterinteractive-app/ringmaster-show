import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class ShowSectionTabs<T> extends StatelessWidget {
  const ShowSectionTabs({
    super.key,
    required this.labels,
    required this.selected,
    required this.onSelected,
  });

  final Map<T, String> labels;
  final T selected;
  final ValueChanged<T>? onSelected;

  @override
  Widget build(BuildContext context) {
    final select = onSelected;
    final tabs = Wrap(
      spacing: AppSpacing.xs,
      children: [
        for (final entry in labels.entries)
          _ShowSectionTab(
            label: entry.value,
            selected: entry.key == selected,
            onPressed: select == null ? null : () => select(entry.key),
          ),
      ],
    );
    return Material(
      color: AppColors.pageBackgroundDeep,
      child: AppTheme.gradientTextScope(
        context,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 992),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.xs,
              ),
              child: SizedBox(width: double.infinity, child: tabs),
            ),
          ),
        ),
      ),
    );
  }
}

class _ShowSectionTab extends StatelessWidget {
  const _ShowSectionTab({
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: selected ? AppColors.gold : Colors.transparent,
            width: 3,
          ),
        ),
      ),
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: selected
              ? AppColors.gold
              : AppColors.headerForeground,
          disabledForegroundColor: AppColors.headerForeground.withValues(
            alpha: .7,
          ),
          minimumSize: const Size(44, 44),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.xs),
          ),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ),
    ),
  );
}
