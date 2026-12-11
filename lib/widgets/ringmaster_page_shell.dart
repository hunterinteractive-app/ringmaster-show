// lib/widgets/ringmaster_page_shell.dart

import 'package:ringmaster_show/services/page_refresh_navigation.dart';
import 'package:flutter/material.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:ringmaster_show/services/app_session.dart';
import 'package:ringmaster_show/screens/show_list_screen.dart';
import '../services/show_assistant_service.dart';
import 'show_layout_scope.dart';

class RingMasterPageShell extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget body;

  final bool showHomeButton;
  final bool showBackButton;
  final VoidCallback? onBack;

  final List<Widget>? actions;
  final Widget? leading;
  final Widget? logo;
  final Widget? headerNavigation;

  final bool useScrollView;
  final EdgeInsetsGeometry bodyPadding;
  final Color? backgroundColor;
  final Color? headerColor;
  final Widget? floatingActionButton;
  final FloatingActionButtonLocation? floatingActionButtonLocation;
  final Widget? bottomNavigationBar;

  final String? showId;
  final bool showHelpButton;

  const RingMasterPageShell({
    super.key,
    required this.title,
    required this.body,
    this.subtitle,
    this.showHomeButton = true,
    this.showBackButton = true,
    this.onBack,
    this.actions,
    this.leading,
    this.logo,
    this.headerNavigation,
    this.useScrollView = false,
    this.bodyPadding = const EdgeInsets.all(16),
    this.backgroundColor,
    this.headerColor,
    this.floatingActionButton,
    this.floatingActionButtonLocation,
    this.bottomNavigationBar,
    this.showId,
    this.showHelpButton = true,
  });

  bool _canPop(BuildContext context) {
    return Navigator.of(context).canPop();
  }

  @override
  Widget build(BuildContext context) {
    final updated = ShowLayoutScope.isUpdated(context);
    ShowAssistantController.instance.register(
      context,
      subtitle == null ? title : "$title — $subtitle",
      showId,
    );
    final isSupportMode = AppSession.isSupportMode;
    final impersonatedLabel =
        AppSession.impersonatedUserName ??
        AppSession.impersonatedUserEmail ??
        AppSession.impersonatedUserId ??
        AppSession.effectiveUserId;
    final screenWidth = MediaQuery.of(context).size.width;

    final isMobile = screenWidth < 700;
    final isTablet = screenWidth >= 700 && screenWidth < 1100;

    final theme = Theme.of(context);
    final topColor = headerColor ?? theme.colorScheme.primary;
    final headerForeground = _foregroundFor(topColor);
    final pageBg = backgroundColor ?? theme.scaffoldBackgroundColor;

    final horizontalPadding = isMobile
        ? 16.0
        : isTablet
        ? 20.0
        : 24.0;

    final topPadding = updated ? 8.0 : (isMobile ? 12.0 : 16.0);
    final bottomRadius = isMobile ? 24.0 : 28.0;
    final pageDecoration = BoxDecoration(
      color: backgroundColor,
      gradient: backgroundColor == null ? AppGradients.page : null,
      borderRadius: BorderRadius.vertical(top: Radius.circular(bottomRadius)),
    );

    final logoSize = updated
        ? 36.0
        : isMobile
        ? 64.0
        : isTablet
        ? 78.0
        : 88.0;

    final titleSize = updated
        ? 20.0
        : isMobile
        ? 24.0
        : isTablet
        ? 34.0
        : 38.0;

    final subtitleSize = updated
        ? 14.0
        : isMobile
        ? 15.0
        : isTablet
        ? 17.0
        : 18.0;

    final iconSize = isMobile ? 22.0 : 24.0;
    final promoteSubtitle =
        updated &&
        (title == 'RingMaster Show' || title == 'RingMaster One Show') &&
        (subtitle?.trim().isNotEmpty ?? false);
    final pageTitle = promoteSubtitle ? subtitle! : title;
    final pageSubtitle = promoteSubtitle ? null : subtitle;
    final subtitleColor = updated
        ? headerForeground
        : headerForeground.withValues(alpha: .82);

    final shouldShowBack =
        leading != null || (showBackButton && _canPop(context));

    Widget resolvedBody = useScrollView
        ? SingleChildScrollView(padding: bodyPadding, child: body)
        : Padding(padding: bodyPadding, child: body);

    if (backgroundColor == null) {
      resolvedBody = Theme(
        data: AppTheme.onGradientTheme(theme),
        child: resolvedBody,
      );
    }

    final resolvedActions = <Widget>[
      ...(actions ?? const []),
      if (showHomeButton && headerNavigation == null)
        IconButton(
          tooltip: 'Home',
          icon: const Icon(Icons.home_outlined),
          onPressed: () {
            Navigator.of(context).pushAndRemoveUntil(
              MaterialPageRoute(
                settings: const RefreshLocation(RefreshPage.home).settings(),
                builder: (_) => const ShowListScreen(),
              ),
              (route) => false,
            );
          },
        ),
      if (showHelpButton)
        IconButton(
          tooltip: 'Ask Chester',
          icon: const Icon(Icons.help_outline),
          onPressed: () => ShowAssistantController.instance.open(
            title: subtitle == null ? title : "$title — $subtitle",
            showId: showId,
          ),
        ),
    ];

    return Scaffold(
      backgroundColor: topColor,
      floatingActionButton: floatingActionButton,
      floatingActionButtonLocation: floatingActionButtonLocation,
      bottomNavigationBar: bottomNavigationBar,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (isSupportMode)
              _SupportModeBanner(
                label: impersonatedLabel,
                onExit: () async {
                  await AppSession.stopImpersonation();
                  if (!context.mounted) return;

                  Navigator.of(context).pushAndRemoveUntil(
                    MaterialPageRoute(
                      settings: const RefreshLocation(
                        RefreshPage.home,
                      ).settings(),
                      builder: (_) => const ShowListScreen(),
                    ),
                    (route) => false,
                  );
                },
              ),
            Container(
              decoration: BoxDecoration(
                color: topColor,
                border: updated ? AppTheme.workspaceHeaderDivider : null,
              ),
              padding: EdgeInsets.fromLTRB(
                horizontalPadding,
                topPadding,
                horizontalPadding,
                updated ? 8 : 18,
              ),
              child: isMobile
                  ? _MobileHeader(
                      title: pageTitle,
                      subtitle: pageSubtitle,
                      logo: logo,
                      leading: leading,
                      showBack: shouldShowBack,
                      onBack: onBack,
                      actions: resolvedActions,
                      topColor: topColor,
                      foregroundColor: headerForeground,
                      subtitleColor: subtitleColor,
                      logoSize: logoSize,
                      titleSize: titleSize,
                      subtitleSize: subtitleSize,
                      iconSize: iconSize,
                    )
                  : _WideHeader(
                      title: pageTitle,
                      subtitle: pageSubtitle,
                      logo: logo,
                      leading: leading,
                      showBack: shouldShowBack,
                      onBack: onBack,
                      actions: resolvedActions,
                      topColor: topColor,
                      foregroundColor: headerForeground,
                      subtitleColor: subtitleColor,
                      logoSize: logoSize,
                      titleSize: titleSize,
                      subtitleSize: subtitleSize,
                      iconSize: iconSize,
                    ),
            ),
            if (headerNavigation != null) headerNavigation!,
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: pageDecoration,
                child: ClipRRect(
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(bottomRadius),
                  ),
                  child: Material(
                    color: backgroundColor == null
                        ? Colors.transparent
                        : pageBg,
                    child: resolvedBody,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SupportModeBanner extends StatelessWidget {
  final String? label;
  final VoidCallback onExit;

  const _SupportModeBanner({required this.label, required this.onExit});

  @override
  Widget build(BuildContext context) {
    final displayLabel = label == null || label!.trim().isEmpty
        ? 'another user'
        : label!.trim();

    return Container(
      width: double.infinity,
      color: AppColors.warningBg,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: SafeArea(
        top: false,
        bottom: false,
        child: Row(
          children: [
            const Icon(
              Icons.visibility_outlined,
              size: 18,
              color: AppColors.warning,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Support Mode — ${AppSession.supportReadOnly ? 'viewing' : 'acting for'} $displayLabel',
                style: const TextStyle(
                  color: AppColors.warning,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: onExit,
              icon: const Icon(Icons.logout, size: 18),
              label: const Text('Exit'),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.warning,
                visualDensity: VisualDensity.compact,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MobileHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? logo;
  final Widget? leading;
  final bool showBack;
  final VoidCallback? onBack;
  final List<Widget> actions;
  final Color topColor;
  final Color foregroundColor;
  final Color subtitleColor;
  final double logoSize;
  final double titleSize;
  final double subtitleSize;
  final double iconSize;

  const _MobileHeader({
    required this.title,
    required this.subtitle,
    required this.logo,
    required this.leading,
    required this.showBack,
    required this.onBack,
    required this.actions,
    required this.topColor,
    required this.foregroundColor,
    required this.subtitleColor,
    required this.logoSize,
    required this.titleSize,
    required this.subtitleSize,
    required this.iconSize,
  });

  @override
  Widget build(BuildContext context) {
    final canShowLogo = logo != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showBack)
              Padding(
                padding: const EdgeInsets.only(right: 8, top: 2),
                child:
                    leading ??
                    IconButton(
                      tooltip: 'Back',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 40,
                        minHeight: 40,
                      ),
                      padding: EdgeInsets.zero,
                      icon: Icon(
                        Icons.arrow_back,
                        color: foregroundColor,
                        size: iconSize,
                      ),
                      onPressed:
                          onBack ?? () => Navigator.of(context).maybePop(),
                    ),
              ),
            if (canShowLogo)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: SizedBox(
                  width: logoSize * 1.6,
                  height: logoSize,
                  child: FittedBox(fit: BoxFit.contain, child: logo),
                ),
              ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: foregroundColor,
                        fontSize: titleSize,
                        fontWeight: FontWeight.w700,
                        height: 1.0,
                      ),
                    ),
                    if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          color: subtitleColor,
                          fontSize: subtitleSize,
                          fontWeight: FontWeight.w400,
                          height: 1.1,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
        if (actions.isNotEmpty) ...[
          const SizedBox(height: 10),
          _LimitedHeaderActions(
            actions: actions,
            foregroundColor: foregroundColor,
            spacing: 6,
          ),
        ],
      ],
    );
  }
}

class _WideHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? logo;
  final Widget? leading;
  final bool showBack;
  final VoidCallback? onBack;
  final List<Widget> actions;
  final Color topColor;
  final Color foregroundColor;
  final Color subtitleColor;
  final double logoSize;
  final double titleSize;
  final double subtitleSize;
  final double iconSize;

  const _WideHeader({
    required this.title,
    required this.subtitle,
    required this.logo,
    required this.leading,
    required this.showBack,
    required this.onBack,
    required this.actions,
    required this.topColor,
    required this.foregroundColor,
    required this.subtitleColor,
    required this.logoSize,
    required this.titleSize,
    required this.subtitleSize,
    required this.iconSize,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        if (showBack)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child:
                leading ??
                IconButton(
                  tooltip: 'Back',
                  icon: Icon(
                    Icons.arrow_back,
                    color: foregroundColor,
                    size: iconSize,
                  ),
                  onPressed: onBack ?? () => Navigator.of(context).maybePop(),
                ),
          ),
        if (logo != null)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: SizedBox(
              width: logoSize * 1.6,
              height: logoSize,
              child: FittedBox(fit: BoxFit.contain, child: logo),
            ),
          ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: foregroundColor,
                  fontSize: titleSize,
                  fontWeight: FontWeight.w700,
                  height: 1.0,
                ),
              ),
              if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  subtitle!,
                  style: TextStyle(
                    color: subtitleColor,
                    fontSize: subtitleSize,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (actions.isNotEmpty)
          _LimitedHeaderActions(
            actions: actions,
            foregroundColor: foregroundColor,
            spacing: 8,
          ),
      ],
    );
  }
}

class _LimitedHeaderActions extends StatelessWidget {
  static const int maxVisibleIcons = 4;
  static const double actionIconSize = 30;

  final List<Widget> actions;
  final Color foregroundColor;
  final double spacing;

  const _LimitedHeaderActions({
    required this.actions,
    required this.foregroundColor,
    required this.spacing,
  });

  @override
  Widget build(BuildContext context) {
    final hasOverflow = actions.length > maxVisibleIcons;
    final directCount = hasOverflow ? maxVisibleIcons - 1 : actions.length;
    final directActions = actions.take(directCount);
    final overflowActions = hasOverflow
        ? actions.skip(directCount).toList()
        : const <Widget>[];

    return Wrap(
      spacing: spacing,
      runSpacing: spacing,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final action in directActions)
          _HeaderActionContainer(
            foregroundColor: foregroundColor,
            child: action,
          ),
        if (overflowActions.isNotEmpty)
          _HeaderOverflowMenu(
            actions: overflowActions,
            foregroundColor: foregroundColor,
          ),
      ],
    );
  }
}

class _HeaderOverflowMenu extends StatelessWidget {
  final List<Widget> actions;
  final Color foregroundColor;

  const _HeaderOverflowMenu({
    required this.actions,
    required this.foregroundColor,
  });

  @override
  Widget build(BuildContext context) {
    final menuActions = actions.map(_HeaderMenuAction.fromWidget).toList();

    return Theme(
      data: AppTheme.menuFocusTheme(Theme.of(context)),
      child: PopupMenuButton<int>(
        tooltip: 'More',
        icon: Icon(
          Icons.more_vert,
          color: foregroundColor,
          size: _LimitedHeaderActions.actionIconSize,
        ),
        onSelected: (index) => menuActions[index].onPressed?.call(),
        itemBuilder: (context) => [
          for (var index = 0; index < menuActions.length; index++)
            PopupMenuItem<int>(
              value: index,
              enabled: menuActions[index].onPressed != null,
              child: Row(
                children: [
                  IconTheme(
                    data: const IconThemeData(color: AppColors.text, size: 24),
                    child: menuActions[index].icon,
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(menuActions[index].label)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _HeaderMenuAction {
  final Widget icon;
  final String label;
  final VoidCallback? onPressed;

  const _HeaderMenuAction({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  factory _HeaderMenuAction.fromWidget(Widget action) {
    if (action is IconButton) {
      return _HeaderMenuAction(
        icon: action.icon,
        label: action.tooltip ?? 'Action',
        onPressed: action.onPressed,
      );
    }

    if (action is Tooltip) {
      return _HeaderMenuAction(
        icon: const Icon(Icons.circle_outlined),
        label: action.message ?? 'Action',
        onPressed: null,
      );
    }

    return const _HeaderMenuAction(
      icon: Icon(Icons.circle_outlined),
      label: 'Action',
      onPressed: null,
    );
  }
}

class _HeaderActionContainer extends StatelessWidget {
  final Widget child;
  final Color foregroundColor;

  const _HeaderActionContainer({
    required this.foregroundColor,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return IconTheme(
      data: IconThemeData(
        color: foregroundColor,
        size: _LimitedHeaderActions.actionIconSize,
      ),
      child: DefaultTextStyle(
        style: TextStyle(color: foregroundColor),
        child: IconButtonTheme(
          data: IconButtonThemeData(
            style: IconButton.styleFrom(
              iconSize: _LimitedHeaderActions.actionIconSize,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

Color _foregroundFor(Color background) {
  return AppColors.headerText;
}
