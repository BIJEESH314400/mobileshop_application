import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../core/models/sale.dart';
import '../../../core/models/service_job.dart';
import '../../../core/routes/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/widgets/app_bottom_nav.dart';
import '../../../core/widgets/exit_confirm_dialog.dart';
import '../../../core/widgets/shimmer_loading.dart';
import '../../chat/bloc/unread_summary_bloc.dart';
import '../../chat/bloc/unread_summary_event.dart';
import '../../chat/bloc/unread_summary_state.dart';
import '../../chat/view/conversation_screen.dart';
import '../../search/view/global_search_screen.dart';
import 'notifications_screen.dart';
import '../../sales/bloc/sales_history_bloc.dart';
import '../../sales/bloc/sales_history_event.dart';
import '../../sales/bloc/sales_history_state.dart';
import '../../reorder/bloc/reorder_bloc.dart';
import '../../reorder/bloc/reorder_event.dart';
import '../../reorder/bloc/reorder_state.dart';
import '../../reorder/view/reorder_suggestions_screen.dart';
import '../../product_requests/bloc/product_requests_bloc.dart';
import '../../product_requests/bloc/product_requests_event.dart';
import '../../product_requests/bloc/product_requests_state.dart';
import '../../profile/bloc/current_user_bloc.dart';
import '../../profile/bloc/current_user_event.dart';
import '../../profile/bloc/current_user_state.dart';
import '../../service/bloc/service_bloc.dart';
import '../../service/bloc/service_event.dart';
import '../../service/bloc/service_state.dart';

final _priceFormat = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
final _timeFormat = DateFormat('h:mm a');
final _dateTimeFormat = DateFormat('d MMM, h:mm a');

/// Recent Sales' row subtitle -- a flat list with no "Today"/"Yesterday"
/// section headers to lean on (unlike Sales History, which always shows
/// the full date+time because its own group header already says which
/// day), so each row has to say which day itself: just the time for
/// today ("12:00 PM"), "Yesterday, 12:00 PM" for yesterday, and the
/// full date for anything older ("12 Sep, 12:00 PM") -- otherwise every
/// row looked like it happened today, no matter how old the sale was.
String _recentSaleTimeLabel(DateTime? createdAt) {
  if (createdAt == null) return 'Just now';
  final now = DateTime.now();
  if (_isSameDay(createdAt, now)) return 'Today, ${_timeFormat.format(createdAt)}';
  final yesterday = now.subtract(const Duration(days: 1));
  if (_isSameDay(createdAt, yesterday)) return 'Yesterday, ${_timeFormat.format(createdAt)}';
  return _dateTimeFormat.format(createdAt);
}

/// Dashboard — matches the CellPoint design canvas (stat grid, quick
/// actions, recent sales, service queue).
///
/// "Recent sales", "Today's Sales" and "Orders Today" are all real,
/// live Firestore data as of 2026-09-22 (via SalesHistoryBloc →
/// SaleRepository.watchSales() — the same bloc/repository method Sales
/// History uses). "Repairs Active", "Low Stock" and the service queue
/// are still the same static reference data the design canvas uses —
/// see the "Async data flow in Bloc" R&D topic for wiring those up too.
///
/// Theme-aware via [AppPalette] (background/card/border/text colors
/// swap with light/dark). The accent-colored "Today's Sales" card and
/// the amber/green status badges (Low Stock, service-queue pills) stay
/// the same solid colors in both themes on purpose — that's a
/// deliberate simplification, not an oversight.
class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    // Dashboard/Home is a navigation root -- AppBottomNav switches
    // tabs with pushReplacement (see its own doc comment), so there is
    // nothing left in the stack to pop back to here. Without this,
    // Android's back button/gesture would close the app immediately
    // with no warning at all. Added 2026-10-28.
    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) async {
        if (didPop) return;
        final shouldExit = await ExitConfirmDialog.show(context);
        if (shouldExit == true) {
          SystemNavigator.pop();
        }
      },
      child: MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => SalesHistoryBloc()..add(const SalesHistorySubscriptionRequested())),
        BlocProvider(create: (_) => UnreadSummaryBloc()..add(const UnreadSummarySubscriptionRequested())),
        BlocProvider(create: (_) => ServiceBloc()..add(const ServiceSubscriptionRequested())),
        BlocProvider(create: (_) => CurrentUserBloc()..add(const CurrentUserRequested())),
        BlocProvider(
          create: (_) => ReorderBloc()
            ..add(const ReorderSubscriptionRequested())
            ..add(const ReorderSalesSubscriptionRequested()),
        ),
        BlocProvider(create: (_) => ProductRequestsBloc()..add(const ProductRequestsSubscriptionRequested())),
      ],
      child: Scaffold(
        backgroundColor: p.background,
        body: SafeArea(
          child: Column(
            children: [
              _Header(palette: p),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _StatGrid(palette: p),
                      const SizedBox(height: 22),
                      _QuickActions(palette: p),
                      const SizedBox(height: 22),
                      _RecentSalesSection(palette: p),
                      const SizedBox(height: 22),
                      _ServiceQueueSection(palette: p),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: const AppBottomNav(current: AppTab.dashboard),
      ),
      ),
    );
  }
}

/// Real "Recent sales" — the 2 most recent completed sales for this
/// shop, live via SalesHistoryBloc. Falls back to a plain message
/// while loading or once it's confirmed there are no sales yet,
/// instead of ever showing made-up names/amounts.
class _RecentSalesSection extends StatelessWidget {
  final AppPalette palette;

  const _RecentSalesSection({required this.palette});

  IconData _paymentIcon(String method) {
    switch (method) {
      case 'upi':
        return Icons.qr_code_rounded;
      case 'card':
        return Icons.credit_card_rounded;
      default:
        return Icons.currency_rupee_rounded;
    }
  }

  String _itemSummary(Sale sale) {
    if (sale.items.isEmpty) return 'No items';
    final first = sale.items.first;
    final firstLabel = '${first.name} ×${first.qty}';
    if (sale.items.length == 1) return firstLabel;
    return '$firstLabel + ${sale.items.length - 1} more';
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SalesHistoryBloc, SalesHistoryState>(
      builder: (context, state) {
        if (state.isLoading && state.sales.isEmpty) {
          return _SectionList(palette: palette, title: 'Recent sales', viewAllRoute: AppRoutes.salesHistory, rows: const []);
        }

        if (state.sales.isEmpty) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Recent sales', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: palette.textPrimary)),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(vertical: 20),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: palette.card,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: palette.border),
                ),
                child: Text('No sales yet', style: TextStyle(fontSize: 13, color: palette.textSecondary)),
              ),
            ],
          );
        }

        final rows = state.sales.take(2).map((sale) {
          return _ListRowData(
            icon: _paymentIcon(sale.paymentMethod),
            iconBg: AppColors.iconTint,
            iconColor: AppColors.accent,
            title: _itemSummary(sale),
            subtitle: _recentSaleTimeLabel(sale.createdAt),
            trailing: _priceFormat.format(sale.total),
          );
        }).toList();

        return _SectionList(palette: palette, title: 'Recent sales', viewAllRoute: AppRoutes.salesHistory, rows: rows);
      },
    );
  }
}

/// Real "Service queue" -- the 2 most recently touched repair jobs that
/// aren't finished yet (Pending/In Progress/Ready), live via ServiceBloc
/// -> ServiceJobRepository.watchJobs(). Added 2026-10-06 once Service
/// Jobs itself went live -- same "falls back to a plain message instead
/// of ever showing made-up data" shape _RecentSalesSection already
/// uses, not _SectionList's own built-in empty state (that one's just a
/// permanent loading spinner, correct only for the "still loading"
/// case, not "confirmed empty").
class _ServiceQueueSection extends StatelessWidget {
  final AppPalette palette;

  const _ServiceQueueSection({required this.palette});

  _ListRowData _rowFor(ServiceJob job) {
    final Color badgeBg;
    final Color badgeColor;
    switch (job.status) {
      case ServiceJobStatus.inProgress:
        badgeBg = AppColors.warningBg;
        badgeColor = AppColors.warningText;
        break;
      case ServiceJobStatus.ready:
        badgeBg = AppColors.successBg;
        badgeColor = AppColors.success;
        break;
      case ServiceJobStatus.completed:
        badgeBg = AppColors.accent.withOpacity(0.10);
        badgeColor = AppColors.accent;
        break;
      case ServiceJobStatus.pending:
        // Same neutral-gray treatment the Service screen's own job
        // cards use for Pending -- follows the theme instead of a
        // fixed brand hue.
        badgeBg = palette.divider;
        badgeColor = palette.textSecondary;
        break;
    }
    final subtitle = job.customerName.isEmpty ? job.deviceModel : '${job.deviceModel} · ${job.customerName}';
    return _ListRowData(
      icon: Icons.bolt_rounded,
      iconBg: badgeBg,
      iconColor: badgeColor,
      title: job.title,
      subtitle: subtitle,
      badgeLabel: job.status.label,
      badgeColor: badgeColor,
      badgeBg: badgeBg,
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ServiceBloc, ServiceState>(
      builder: (context, state) {
        if (state.isLoading && state.jobs.isEmpty) {
          return _SectionList(palette: palette, title: 'Service queue', viewAllRoute: AppRoutes.service, rows: const []);
        }

        final active = state.jobs.where((j) => j.status != ServiceJobStatus.completed).toList();

        if (active.isEmpty) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Service queue', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: palette.textPrimary)),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(vertical: 20),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: palette.card,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: palette.border),
                ),
                child: Text('No repairs in the queue', style: TextStyle(fontSize: 13, color: palette.textSecondary)),
              ),
            ],
          );
        }

        final rows = active.take(2).map(_rowFor).toList();
        return _SectionList(palette: palette, title: 'Service queue', viewAllRoute: AppRoutes.service, rows: rows);
      },
    );
  }
}

class _Header extends StatelessWidget {
  final AppPalette palette;

  const _Header({required this.palette});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          BlocBuilder<CurrentUserBloc, CurrentUserState>(
            builder: (context, userState) {
              final name = userState.user?.displayName;
              final greeting = (name == null || name.isEmpty) ? _greetingPrefix() : '${_greetingPrefix()}, $name';
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    greeting,
                    style: TextStyle(fontSize: 13, color: palette.textSecondary, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '4B Mobiles',
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700, letterSpacing: -0.2, color: palette.textPrimary),
                  ),
                ],
              );
            },
          ),
          Row(
            children: [
              _IconButton(
                palette: palette,
                icon: Icons.search_rounded,
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const GlobalSearchScreen())),
              ),
              const SizedBox(width: 10),
              BlocBuilder<UnreadSummaryBloc, UnreadSummaryState>(
                builder: (context, state) {
                  return _IconButton(
                    palette: palette,
                    icon: Icons.notifications_outlined,
                    showDot: state.hasUnread,
                    onTap: () => _openNotifications(context),
                  );
                },
              ),
              const SizedBox(width: 10),
              BlocBuilder<ProductRequestsBloc, ProductRequestsState>(
                builder: (context, state) {
                  return _IconButton(
                    palette: palette,
                    icon: Icons.bookmark_add_outlined,
                    badgeCount: state.requests.length,
                    onTap: () => Navigator.of(context).pushNamed(AppRoutes.productRequests),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  // Pushes the dedicated Notifications page, re-providing this
  // screen's UnreadSummaryBloc instance -- Navigator.push's route sits
  // outside this screen's own BlocProvider in the widget tree, same
  // reason the old bottom sheet needed BlocProvider.value.
  void _openNotifications(BuildContext context) {
    final bloc = context.read<UnreadSummaryBloc>();
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => BlocProvider.value(
        value: bloc,
        child: NotificationsScreen(currentUser: bloc.state.currentUser),
      ),
    ));
  }
}

class _IconButton extends StatelessWidget {
  final AppPalette palette;
  final IconData icon;
  final VoidCallback onTap;
  final bool showDot;
  /// When > 0, shows a small numbered badge instead of the plain dot --
  /// used by the "Waiting Customers" icon (added 2026-10-07) so staff
  /// see how many without opening the list, same spot/style the
  /// notifications bell's dot already uses.
  final int badgeCount;

  const _IconButton({
    required this.palette,
    required this.icon,
    required this.onTap,
    this.showDot = false,
    this.badgeCount = 0,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: palette.card,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: palette.border),
            ),
            child: Icon(icon, size: 18, color: palette.textPrimary),
          ),
          if (showDot)
            Positioned(
              top: 8,
              right: 9,
              child: Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: AppColors.danger,
                  shape: BoxShape.circle,
                  border: Border.all(color: palette.card, width: 1.5),
                ),
              ),
            ),
          if (badgeCount > 0)
            Positioned(
              top: -5,
              right: -5,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1.5),
                constraints: const BoxConstraints(minWidth: 17),
                decoration: BoxDecoration(
                  color: AppColors.danger,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: palette.card, width: 1.5),
                ),
                child: Text(
                  badgeCount > 9 ? '9+' : '$badgeCount',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Colors.white),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

bool _isSameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// "Good morning"/"Good afternoon"/"Good evening" based on the device's
/// current local time -- same device-clock reasoning _StatGrid already
/// uses for "today"/"yesterday", just for a greeting instead of a date
/// comparison.
String _greetingPrefix() {
  final hour = DateTime.now().hour;
  if (hour < 12) return 'Good morning';
  if (hour < 17) return 'Good afternoon';
  return 'Good evening';
}

/// Today's Sales + Orders Today, computed live from the same
/// SalesHistoryBloc stream Recent Sales uses (SaleRepository.watchSales()
/// — every sale for this shop, so "today"/"yesterday" are worked out
/// here by comparing each sale's createdAt to the device's current
/// date). Repairs Active / Low Stock are still static — no Service/
/// Products live-count wiring exists yet for those.
// Pushes the Reorder Suggestions page, re-providing this screen's
// ReorderBloc instance -- Navigator.push's route sits outside this
// screen's own BlocProvider in the widget tree, same reason
// _openNotifications needs BlocProvider.value for UnreadSummaryBloc.
void _openReorderSuggestions(BuildContext context) {
  final bloc = context.read<ReorderBloc>();
  Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => BlocProvider.value(
      value: bloc,
      child: const ReorderSuggestionsScreen(),
    ),
  ));
}

class _StatGrid extends StatelessWidget {
  final AppPalette palette;

  const _StatGrid({required this.palette});

  // The "low stock" cutoff used to be a plain fixed constant here --
  // it's now ReorderState.staticLowStockThreshold (same value, 5),
  // used only as the fallback for a product with no recent sales to
  // compute a real sell-through-speed runway from. See ReorderBloc.

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SalesHistoryBloc, SalesHistoryState>(
      builder: (context, state) {
        final now = DateTime.now();
        final yesterday = now.subtract(const Duration(days: 1));

        double todayTotal = 0;
        double yesterdayTotal = 0;
        var ordersToday = 0;
        var ordersYesterday = 0;

        for (final sale in state.sales) {
          final at = sale.createdAt ?? now; // a just-written sale may not have its server timestamp back yet
          if (_isSameDay(at, now)) {
            todayTotal += sale.total;
            ordersToday++;
          } else if (_isSameDay(at, yesterday)) {
            yesterdayTotal += sale.total;
            ordersYesterday++;
          }
        }

        String salesTrend;
        Color salesTrendColor = const Color(0xFFB9F5CE);
        var showSalesTrendIcon = true;
        IconData salesTrendIcon = Icons.trending_up_rounded;
        if (yesterdayTotal <= 0) {
          showSalesTrendIcon = false;
          salesTrend = todayTotal > 0 ? 'No sales yesterday to compare' : 'No sales yet today';
        } else {
          final changePct = ((todayTotal - yesterdayTotal) / yesterdayTotal * 100).round();
          if (changePct < 0) salesTrendColor = const Color(0xFFFFC9C9);
          salesTrendIcon = changePct < 0 ? Icons.trending_down_rounded : Icons.trending_up_rounded;
          salesTrend = '${changePct >= 0 ? '+' : ''}$changePct% vs yesterday';
        }

        String ordersTrend;
        if (ordersYesterday == 0 && ordersToday == 0) {
          ordersTrend = 'No orders yet today';
        } else {
          final diff = ordersToday - ordersYesterday;
          ordersTrend = diff == 0
              ? 'Same as yesterday'
              : '${diff > 0 ? '+' : ''}$diff vs yesterday';
        }

        return BlocBuilder<ServiceBloc, ServiceState>(
          builder: (context, serviceState) {
            // "Repairs Active" -- live as of 2026-10-06, once Service
            // Jobs itself went real. Active = anything not yet picked
            // up (Pending/In Progress/Ready); the trend line calls out
            // how many of those are specifically ready for pickup, the
            // most actionable subset, same "honest fallback instead of
            // a fabricated number" idea as the sales trend above.
            final activeRepairs = serviceState.jobs.where((j) => j.status != ServiceJobStatus.completed).toList();
            final readyRepairs = activeRepairs.where((j) => j.status == ServiceJobStatus.ready).length;
            final String repairsTrend;
            if (activeRepairs.isEmpty) {
              repairsTrend = 'No repairs in progress';
            } else if (readyRepairs > 0) {
              repairsTrend = '$readyRepairs ready for pickup';
            } else {
              repairsTrend = 'In the queue';
            }

            return BlocBuilder<ReorderBloc, ReorderState>(
              builder: (context, reorderState) {
                // "Low Stock" -- live as of 2026-10-06, made smart
                // (sell-through-speed based, not just a fixed stock
                // count) as part of the Smart Low-Stock Alert AI
                // feature, 2026-12-01 -- see ReorderBloc/ReorderState.
                // Same honest-fallback idea as the other 3 cards: no
                // reorder needed shows a calm message instead of a
                // scary-looking static "3 items".
                final suggestions = reorderState.suggestions;
                final lowStockCount = suggestions.length;
                final lowStockOk = lowStockCount == 0;
                final mostUrgent = suggestions.isEmpty ? null : suggestions.first;
                final String lowStockTrend;
                if (lowStockOk) {
                  lowStockTrend = 'All stocked up';
                } else if (mostUrgent != null && mostUrgent.daysRemaining != null) {
                  final days = mostUrgent.daysRemaining!.round();
                  lowStockTrend = days <= 0
                      ? '${mostUrgent.product.name} is out'
                      : '${mostUrgent.product.name} in ${days}d';
                } else {
                  lowStockTrend = 'Tap for details';
                }

                if ((state.isLoading && state.sales.isEmpty) ||
                    (serviceState.isLoading && serviceState.jobs.isEmpty) ||
                    (reorderState.isLoading && reorderState.products.isEmpty)) {
                  return const ShimmerStatGrid();
                }

                return GridView.count(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisCount: 2,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 1.5,
                  children: [
                    _StatCard(
                      label: "Today's Sales",
                      value: _priceFormat.format(todayTotal),
                      labelColor: Colors.white70,
                      valueColor: Colors.white,
                      background: AppColors.accent,
                      decorative: true,
                      trend: salesTrend,
                      trendColor: salesTrendColor,
                      showTrendIcon: showSalesTrendIcon,
                      trendIcon: salesTrendIcon,
                    ),
                    _StatCard(
                      label: 'Orders Today',
                      value: '$ordersToday',
                      labelColor: palette.textSecondary,
                      valueColor: palette.textPrimary,
                      background: palette.card,
                      border: palette.border,
                      trend: ordersTrend,
                      trendColor: palette.textSecondary,
                    ),
                    _StatCard(
                      label: 'Repairs Active',
                      value: '${activeRepairs.length}',
                      labelColor: palette.textSecondary,
                      valueColor: palette.textPrimary,
                      background: palette.card,
                      border: palette.border,
                      trend: repairsTrend,
                      trendColor: palette.textSecondary,
                    ),
                    GestureDetector(
                      onTap: () => _openReorderSuggestions(context),
                      child: _StatCard(
                        label: 'Low Stock',
                        value: lowStockOk ? '0 items' : '$lowStockCount item${lowStockCount == 1 ? '' : 's'}',
                        labelColor: lowStockOk ? palette.textSecondary : AppColors.warningText,
                        valueColor: lowStockOk ? palette.textPrimary : AppColors.warningText,
                        background: lowStockOk ? palette.card : AppColors.warningBg,
                        border: lowStockOk ? palette.border : null,
                        trend: lowStockTrend,
                        trendColor: lowStockOk ? palette.textSecondary : AppColors.warningText,
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }
}

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final Color labelColor;
  final Color valueColor;
  final Color background;
  final Color? border;
  final String trend;
  final Color trendColor;
  final bool showTrendIcon;
  final IconData trendIcon;

  /// True only for "Today's Sales" -- swaps the flat [background] fill
  /// for a soft gradient (derived from it, so it still tracks whichever
  /// accent theme is active) plus a large faint rupee-symbol watermark
  /// in the corner, per the client's reference mockup. The other 3
  /// stat cards stay flat.
  final bool decorative;

  const _StatCard({
    required this.label,
    required this.value,
    required this.labelColor,
    required this.valueColor,
    required this.background,
    this.border,
    required this.trend,
    required this.trendColor,
    this.showTrendIcon = false,
    this.trendIcon = Icons.trending_up_rounded,
    this.decorative = false,
  });

  @override
  Widget build(BuildContext context) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: labelColor)),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 350),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(begin: const Offset(0, 0.3), end: Offset.zero).animate(animation),
              child: child,
            ),
          ),
          child: Text(
            value,
            key: ValueKey(value),
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: valueColor),
          ),
        ),
        Row(
          children: [
            if (showTrendIcon) ...[
              Icon(trendIcon, size: 13, color: trendColor),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                trend,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: trendColor),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ],
    );

    if (!decorative) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(16),
          border: border == null ? null : Border.all(color: border!),
        ),
        child: content,
      );
    }

    // Decorative variant ("Today's Sales" only): a soft gradient
    // derived from `background` via Color.lerp (so it stays correct
    // whichever of the 6 accent themes is active, not hardcoded
    // orange) plus a large, faint rotated rupee-symbol watermark
    // bottom-right, clipped to the card's own rounded corners.
    final gradientStart = Color.lerp(background, Colors.white, 0.18)!;
    final gradientEnd = Color.lerp(background, Colors.black, 0.22)!;

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [gradientStart, gradientEnd],
          ),
        ),
        child: Stack(
          children: [
            Positioned(
              right: -18,
              bottom: -26,
              child: Transform.rotate(
                angle: -0.35,
                child: Text(
                  '₹',
                  style: TextStyle(
                    fontSize: 96,
                    fontWeight: FontWeight.w800,
                    height: 1,
                    color: Colors.white.withOpacity(0.12),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: content,
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickActions extends StatelessWidget {
  final AppPalette palette;

  const _QuickActions({required this.palette});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Quick actions', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: palette.textPrimary)),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _QuickAction(
              palette: palette,
              icon: Icons.shopping_bag_outlined,
              label: 'New Sale',
              onTap: () => Navigator.of(context).pushNamed(AppRoutes.sales),
            ),
            _QuickAction(
              palette: palette,
              icon: Icons.inventory_2_outlined,
              label: 'Add Product',
              onTap: () => Navigator.of(context).pushNamed(AppRoutes.addProduct),
            ),
            _QuickAction(
              palette: palette,
              icon: Icons.bolt_rounded,
              label: 'New Repair',
              onTap: () => Navigator.of(context).pushNamed(AppRoutes.service),
            ),
            _QuickAction(
              palette: palette,
              icon: Icons.people_outline,
              label: 'Customers',
              onTap: () => Navigator.of(context).pushNamed(AppRoutes.customers),
            ),
          ],
        ),
      ],
    );
  }
}

class _QuickAction extends StatelessWidget {
  final AppPalette palette;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _QuickAction({required this.palette, required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: const Color(0xFFEEF0FE),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(icon, size: 21, color: AppColors.accent),
          ),
          const SizedBox(height: 7),
          SizedBox(
            width: 68,
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: palette.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

class _ListRowData {
  final IconData icon;
  final Color iconBg;
  final Color iconColor;
  final String title;
  final String subtitle;
  final String? trailing;
  final String? badgeLabel;
  final Color? badgeColor;
  final Color? badgeBg;

  const _ListRowData({
    required this.icon,
    required this.iconBg,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    this.trailing,
    this.badgeLabel,
    this.badgeColor,
    this.badgeBg,
  });
}

class _SectionList extends StatelessWidget {
  final AppPalette palette;
  final String title;
  final String viewAllRoute;
  final List<_ListRowData> rows;

  const _SectionList({required this.palette, required this.title, required this.viewAllRoute, required this.rows});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(title, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: palette.textPrimary)),
            GestureDetector(
              onTap: () => Navigator.of(context).pushNamed(viewAllRoute),
              child: Text(
                'View all',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.accent),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            color: palette.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: palette.border),
          ),
          child: Column(
            children: [
              if (rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: palette.textSecondary),
                    ),
                  ),
                ),
              for (var i = 0; i < rows.length; i++)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  decoration: BoxDecoration(
                    border: i == rows.length - 1
                        ? null
                        : Border(bottom: BorderSide(color: palette.divider)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(color: rows[i].iconBg, borderRadius: BorderRadius.circular(11)),
                        child: Icon(rows[i].icon, size: 17, color: rows[i].iconColor),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(rows[i].title, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: palette.textPrimary)),
                            const SizedBox(height: 2),
                            Text(
                              rows[i].subtitle,
                              style: TextStyle(fontSize: 12, color: palette.textSecondary, fontWeight: FontWeight.w500),
                            ),
                          ],
                        ),
                      ),
                      if (rows[i].trailing != null)
                        Text(rows[i].trailing!, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: palette.textPrimary)),
                      if (rows[i].badgeLabel != null)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(color: rows[i].badgeBg, borderRadius: BorderRadius.circular(999)),
                          child: Text(
                            rows[i].badgeLabel!,
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: rows[i].badgeColor),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
