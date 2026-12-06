import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../widgets/grid_scroll_container.dart';
import '../../state/groups_provider.dart';
import '../../state/products_without_groups_provider.dart';
import '../../state/page_refresh_provider.dart';
import '../../state/online_brand_selection_provider.dart';
import '../../state/online_customer_info_provider.dart';
import '../../state/online_purchase_criteria_provider.dart';
import '../../state/online_flow_state_provider.dart';
import '../../routing/route_names.dart';
import '../../app/app_env.dart';
import '../../app/app_cache_manager.dart';
import '../../app/app_scroll_behavior.dart';
import '../../widgets/history_text_field.dart';
import '../../app/app_theme.dart';
import '../../state/session_provider.dart';
import '../account/transaction_history_page.dart' show TransactionDetailOpener;
import '../../state/today_summary_provider.dart';
import '../../state/recent_activity_provider.dart';
import '../../state/current_balance_provider.dart';
import '../../widgets/currency_card_strip.dart';
import '../../data/models/transaction_history.dart';
import 'package:intl/intl.dart';
import '../../utils/money_format.dart';
import '../../widgets/status_pill.dart';
import '../../widgets/count_up_text.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/skeleton.dart';
import '../../state/favorite_brands_provider.dart';
import '../../state/purchase_prefill_provider.dart';
import '../../utils/media_url.dart' as media;

// Device-local list of recently opened brand groups (V2 "Recent" row).
const _kRecentDetails = 'home.recent_details';
const _kRecentMax = 10;

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  final _qCtl = TextEditingController();
  final _pageScrollController = ScrollController();

  String get _q => _qCtl.text.trim();

  // Prevent repeated pre-cache attempts across rebuilds.
  final Set<String> _precachedIconUrls = <String>{};

  // One horizontal controller per section (for smooth scroll + scrollbar)
  final Map<int, ScrollController> _hCtrls = {};
  ScrollController _ctrlFor(int sectionId) =>
      _hCtrls.putIfAbsent(sectionId, () => ScrollController());

  // Sections whose header was tapped → shown as a multi-row grid
  // instead of the one-line horizontal scroller.
  final Set<int> _expandedSections = <int>{};
  static const double _gridCellMinWidth = 100; // card (84) + padding (16)

  // V2: selected category chip (null = All) and recently opened group ids.
  int? _v2Category;
  List<int> _recentIds = const [];

  Future<void> _loadRecent() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ids = (prefs.getStringList(_kRecentDetails) ?? const [])
          .map(int.tryParse)
          .whereType<int>()
          .toList();
      if (mounted) setState(() => _recentIds = ids);
    } catch (_) {
      // Best-effort convenience only.
    }
  }

  Future<void> _rememberRecent(int detailId) async {
    final ids = [detailId, ..._recentIds.where((i) => i != detailId)]
        .take(_kRecentMax)
        .toList();
    _recentIds = ids;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_kRecentDetails, ids.map((i) => '$i').toList());
    } catch (_) {}
  }

  void _openDetail(HomeDetail d) {
    _rememberRecent(d.id);
    context.go('${R.onlineBrands}/${d.id}');
  }

  void _toggleSection(int sectionId) {
    setState(() {
      if (!_expandedSections.remove(sectionId)) {
        _expandedSections.add(sectionId);
      }
    });
  }

  String _mediaUrl(String avatar) {
    // API returns "/media/..." → make absolute using base (…/api/ → /)
    final root = AppEnv.base.replaceFirst(RegExp(r'/api/?$'), '/');
    if (avatar.startsWith('http')) {
      return avatar.startsWith('https')
          ? avatar
          : avatar.replaceFirst('http:', 'https:');
    }
    return '$root${avatar.replaceFirst(RegExp(r'^/'), '')}';
  }

  void _precacheSectionIcons(BuildContext context, List<HomeSection> sections) {
    for (final sec in sections) {
      for (final d in sec.details) {
        final url = _mediaUrl(d.avatar);
        if (url.isEmpty) continue;
        if (!_precachedIconUrls.add(url)) continue;

        precacheImage(
          CachedNetworkImageProvider(
            url,
            cacheManager: AppCacheManager.images,
          ),
          context,
          onError: (e, s) {},
        );
      }
    }
  }

  @override
  void initState() {
    super.initState();

    _qCtl.addListener(() {
      if (!mounted) return;
      setState(() {}); // live filter as user types
    });
    _loadRecent();

    // Load sections on first frame (no extra fetch if already loaded)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(onlineFlowProvider.notifier).resetAll();
      ref.read(onlineBrandSelectionProvider.notifier).state = null;
      ref.read(onlinePurchaseCriteriaProvider.notifier).state = null;
      ref.read(onlineCustomerInfoProvider.notifier).state = null;
      ref.read(groupsProvider.notifier).refresh(force: false);
      ref.read(productsWithoutGroupsProvider.notifier).refresh(force: false);
      _refreshToday();
    });
    _liveTimer = Timer.periodic(_liveEvery, (_) => _liveTick());
  }

  /// V2 Home keeps its live parts fresh while on screen: every 30 s the
  /// Live activity list and the today card (incl. "N processing") reload,
  /// so new orders and status changes made elsewhere show up without a
  /// manual Refresh. Paused when another page is on top. Status checks of
  /// processing orders still run faster through the pending-orders tracker.
  static const _liveEvery = Duration(seconds: 30);
  Timer? _liveTimer;

  void _liveTick() {
    if (!mounted) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    _refreshToday();
  }

  /// V2 only: today's sales card (one light request; V1 never asks).
  void _refreshToday() {
    if (ref.read(sessionProvider).appDesign != AppDesign.v2) return;
    ref.read(todaySummaryProvider.notifier).refresh();
    ref.read(recentActivityProvider.notifier).refresh();
  }

  @override
  void dispose() {
    _liveTimer?.cancel();
    _qCtl.dispose();
    _pageScrollController.dispose();
    for (final c in _hCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Switched to V2 while on Home: load the today card now.
    ref.listen<AppDesign>(sessionProvider.select((s) => s.appDesign),
        (prev, next) {
      if (prev != next && next == AppDesign.v2) _refreshToday();
    });
    ref.listen<int>(pageRefreshPulseProvider, (prev, next) {
      if (prev == next) return;
      final route = ModalRoute.of(context);
      if (route == null || route.isCurrent != true) return;
      // Refresh Home sections
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(groupsProvider.notifier).refresh(force: true);
        ref.read(productsWithoutGroupsProvider.notifier).refresh(force: true);
        _refreshToday();
      });
    });

    final async = ref.watch(groupsProvider);
    final productsAsync = ref.watch(productsWithoutGroupsProvider);
    final v2 =
        ref.watch(sessionProvider.select((s) => s.appDesign)) == AppDesign.v2;

    final page = ScrollConfiguration(
        // Keep horizontal section rows clean while forcing a visible vertical
        // scrollbar for the main Home page content.
        behavior: const EvolutionScrollBehavior(showScrollbars: false),
        child: GridScrollContainer(
          controller: _pageScrollController,
          showScrollbar: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (v2)
                _V2Greeting(
                    name: ref.watch(sessionProvider.select((s) => s.username))),
              if (v2) const _V2BalanceCard(),
              // ===== Search row (visual only for now) =====
              if (v2)
                _v2Search()
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: HistoryTextField(
                          historyKey: 'home.product_search',
                          controller: _qCtl,
                          style: const TextStyle(fontSize: 13),
                          decoration: const InputDecoration(
                            hintText: 'Search products…',
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            prefixIcon: Icon(Icons.search),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Focus(
                        canRequestFocus: false,
                        descendantsAreFocusable: false,
                        child: FilledButton(
                          onPressed: _qCtl.text.isEmpty
                              ? null
                              : () {
                                  _qCtl.clear();
                                  FocusScope.of(context).unfocus();
                                },
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            textStyle: const TextStyle(fontSize: 13),
                          ),
                          child: const Text('Clear'),
                        ),
                      ),
                    ],
                  ),
                ),

              // ===== Sections =====
              async.when(
                loading: () => v2
                    ? const Padding(
                        padding: EdgeInsets.fromLTRB(12, 8, 12, 0),
                        child: SkeletonGrid(
                            count: 10, tileWidth: 100, tileHeight: 102),
                      )
                    : const _Skeleton(),
                error: (e, _) => Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    e.toString().replaceFirst('Exception: ', ''),
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
                data: (sections) {
                  if (sections.isEmpty) {
                    if (v2) {
                      return EmptyState(
                        icon: Icons.storefront_outlined,
                        title: 'Nothing to show yet',
                        message: 'The catalogue is empty or still loading.',
                        actionLabel: 'Refresh',
                        actionIcon: Icons.refresh,
                        onAction: () => ref
                            .read(groupsProvider.notifier)
                            .refresh(force: true),
                      );
                    }
                    return const Padding(
                      padding: EdgeInsets.only(top: 24),
                      child: Center(child: Text('No sections available.')),
                    );
                  }

                  final q = _q;
                  final filteredSections = _filterSections(sections, q);

                  if (q.isNotEmpty && filteredSections.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (v2)
                            EmptyState(
                              compact: true,
                              icon: Icons.search_off_rounded,
                              title: 'No matches for "$q"',
                              message: 'Try another word, or a brand name.',
                              actionLabel: 'Clear search',
                              actionIcon: Icons.close,
                              onAction: () {
                                _qCtl.clear();
                                FocusScope.of(context).unfocus();
                              },
                            )
                          else
                            const Center(child: Text('No matches.')),
                          if (q.length >= 3)
                            _ProductsWithoutGroupsSection(
                              query: q,
                              productsAsync: productsAsync,
                            ),
                        ],
                      ),
                    );
                  }

                  // Smooth first render/scroll on mobile by pre-caching section icons.
                  _precacheSectionIcons(context, filteredSections);

                  if (v2) {
                    return _buildV2Sections(
                        sections, filteredSections, q, productsAsync);
                  }

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: filteredSections.length,
                        itemBuilder: (ctx, i) {
                          final sec = filteredSections[i];
                          final isLast = i == filteredSections.length - 1;
                          final hCtrl = _ctrlFor(sec.id);
                          final isExpanded = _expandedSections.contains(sec.id);

                          Widget cardFor(HomeDetail d) => _GroupCard(
                                title: d.name,
                                imageUrl: _mediaUrl(d.avatar),
                                onTap: () => _openDetail(d),
                              );

                          return LayoutBuilder(
                            builder: (ctx, constraints) => Column(
                              children: [
                                Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 10),
                                  child: IntrinsicHeight(
                                    child: Row(
                                      // Ensure left rail spans row height -> true vertical centering
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        // Vertical category label (left rail)
                                        // Tap → toggle one-line row / multi-row grid.
                                        InkWell(
                                          onTap: () => _toggleSection(sec.id),
                                          canRequestFocus: false,
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          child: SizedBox(
                                            width: 44,
                                            child: Center(
                                              child: RotatedBox(
                                                quarterTurns: 3,
                                                child: Text(
                                                  sec.name.toUpperCase(),
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .labelSmall
                                                      ?.copyWith(
                                                        letterSpacing: 1.2,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color: Theme.of(context)
                                                            .colorScheme
                                                            .onSurface
                                                          ..withValues(
                                                              alpha: .65),
                                                      ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),

                                        Expanded(
                                          child: isExpanded
                                              // Expanded: multi-row grid, as many
                                              // cards per row as the width fits.
                                              ? Builder(builder: (_) {
                                                  // Row width minus rail (44) + gap (8).
                                                  final gridW = (constraints
                                                              .maxWidth -
                                                          52)
                                                      .clamp(
                                                          0.0, double.infinity);
                                                  final fit = (gridW /
                                                          _gridCellMinWidth)
                                                      .floor();
                                                  final cols =
                                                      fit < 1 ? 1 : fit;
                                                  final cellW = gridW / cols;
                                                  return Wrap(
                                                    runSpacing: 12,
                                                    children: sec.details
                                                        .map((d) => SizedBox(
                                                              key: ValueKey(
                                                                  d.id),
                                                              width: cellW,
                                                              child: Center(
                                                                child:
                                                                    cardFor(d),
                                                              ),
                                                            ))
                                                        .toList(),
                                                  );
                                                })
                                              // Collapsed: one-line horizontal scroller with cards
                                              : SingleChildScrollView(
                                                  controller: hCtrl,
                                                  scrollDirection:
                                                      Axis.horizontal,
                                                  physics:
                                                      const BouncingScrollPhysics(),
                                                  child: Row(
                                                    children:
                                                        sec.details.map((d) {
                                                      return Padding(
                                                        key: ValueKey(d.id),
                                                        padding:
                                                            const EdgeInsets
                                                                .symmetric(
                                                          horizontal: 8,
                                                        ),
                                                        child: cardFor(d),
                                                      );
                                                    }).toList(),
                                                  ),
                                                ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (!isLast) const Divider(height: 16),
                              ],
                            ),
                          );
                        },
                      ),
                      if (q.length >= 3)
                        _ProductsWithoutGroupsSection(
                          query: q,
                          productsAsync: productsAsync,
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ));

    if (!v2) return page;
    // V2 on wide screens: live activity column beside the catalogue.
    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth < 1100) return page;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: page),
          const SizedBox(width: 340, child: _V2LiveFeed()),
        ],
      );
    });
  }

  // ───────────────────────────── V2 Clean ─────────────────────────────

  Widget _v2Search() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      child: HistoryTextField(
        historyKey: 'home.product_search',
        controller: _qCtl,
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          hintText: 'Search brands and products…',
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _qCtl.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear',
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    _qCtl.clear();
                    FocusScope.of(context).unfocus();
                  },
                ),
        ),
        onChanged: (_) => setState(() {}),
      ),
    );
  }

  Widget _buildV2Sections(
    List<HomeSection> all,
    List<HomeSection> filtered,
    String q,
    AsyncValue<List<ProductWithoutGroup>> productsAsync,
  ) {
    // A chip whose section vanished after a refresh falls back to All.
    if (_v2Category != null && !all.any((s) => s.id == _v2Category)) {
      _v2Category = null;
    }
    final shown = _v2Category == null
        ? filtered
        : filtered.where((s) => s.id == _v2Category).toList();

    // Recent: ids resolved against the live catalogue, in recency order.
    final byId = {
      for (final s in all)
        for (final d in s.details) d.id: d,
    };
    final recent =
        _recentIds.map((i) => byId[i]).whereType<HomeDetail>().toList();
    final showRecent = q.isEmpty && _v2Category == null && recent.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Category chips
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              _V2Chip(
                label: 'All',
                selected: _v2Category == null,
                onTap: () => setState(() => _v2Category = null),
              ),
              for (final s in all)
                _V2Chip(
                  label: s.name,
                  selected: _v2Category == s.id,
                  onTap: () => setState(
                      () => _v2Category = _v2Category == s.id ? null : s.id),
                ),
            ],
          ),
        ),
        if (q.isEmpty && _v2Category == null) const _V2StarredRow(),
        if (showRecent) ...[
          const _V2SectionHeader(title: 'Recent'),
          SizedBox(
            height: 112,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final d in recent)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: _V2Tile(
                      title: d.name,
                      imageUrl: _mediaUrl(d.avatar),
                      onTap: () => _openDetail(d),
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (shown.isEmpty)
          EmptyState(
            compact: true,
            icon: Icons.search_off_rounded,
            title: 'No matches',
            message: 'Nothing in this category matches your search.',
            actionLabel: 'Show all',
            actionIcon: Icons.apps_rounded,
            onAction: () => setState(() => _v2Category = null),
          ),
        for (final sec in shown) ...[
          _V2SectionHeader(
            title: sec.name,
            // A single chosen category always shows as a full grid.
            action: _v2Category != null
                ? null
                : (_expandedSections.contains(sec.id)
                    ? 'Show less'
                    : 'See all'),
            onAction: () => _toggleSection(sec.id),
          ),
          if (_v2Category != null || _expandedSections.contains(sec.id))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              // As many columns as fit the width; tiles stretch to fill it.
              child: LayoutBuilder(builder: (context, c) {
                const gap = 10.0;
                const minTile = 84.0;
                final cols =
                    ((c.maxWidth + gap) / (minTile + gap)).floor().clamp(1, 99);
                final tileW =
                    ((c.maxWidth - gap * (cols - 1)) / cols).floorToDouble();
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (final d in sec.details)
                      _V2Tile(
                        key: ValueKey(d.id),
                        width: tileW,
                        title: d.name,
                        imageUrl: _mediaUrl(d.avatar),
                        onTap: () => _openDetail(d),
                      ),
                  ],
                );
              }),
            )
          else
            SizedBox(
              height: 112,
              child: ListView(
                controller: _ctrlFor(sec.id),
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final d in sec.details)
                    Padding(
                      key: ValueKey(d.id),
                      padding: const EdgeInsets.only(right: 10),
                      child: _V2Tile(
                        title: d.name,
                        imageUrl: _mediaUrl(d.avatar),
                        onTap: () => _openDetail(d),
                      ),
                    ),
                ],
              ),
            ),
        ],
        if (q.length >= 3)
          _ProductsWithoutGroupsSection(
            query: q,
            productsAsync: productsAsync,
          ),
        const SizedBox(height: 16),
      ],
    );
  }

  List<HomeSection> _filterSections(List<HomeSection> sections, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return sections;

    final tokens = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) return sections;

    bool matches(String haystack) {
      final h = haystack.toLowerCase();
      return tokens.every(h.contains);
    }

    final out = <HomeSection>[];
    for (final sec in sections) {
      final details = sec.details.where((d) {
        final hay = '${sec.name} ${d.name} ${d.search}'.trim();
        return matches(hay);
      }).toList(growable: false);

      if (details.isEmpty) continue;
      out.add(HomeSection(id: sec.id, name: sec.name, details: details));
    }
    return out;
  }
}

class _ProductsWithoutGroupsSection extends StatelessWidget {
  final String query;
  final AsyncValue<List<ProductWithoutGroup>> productsAsync;

  const _ProductsWithoutGroupsSection({
    required this.query,
    required this.productsAsync,
  });

  List<ProductWithoutGroup> _filterProducts(
      List<ProductWithoutGroup> products) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final tokens = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) return const [];

    bool matches(String haystack) {
      final h = haystack.toLowerCase();
      return tokens.every(h.contains);
    }

    return products.where((p) {
      final hay = '${p.alt} ${p.name} ${p.id} ${p.sectorName}'.trim();
      return matches(hay);
    }).toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              'Other Products',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
          const SizedBox(height: 10),
          productsAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: LinearProgressIndicator(minHeight: 2),
            ),
            error: (e, _) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                e.toString().replaceFirst('Exception: ', ''),
                style: TextStyle(color: cs.error),
              ),
            ),
            data: (list) {
              final filtered = _filterProducts(list);
              if (filtered.isEmpty) {
                return const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Text('No products.'));
              }

              // Safety cap to avoid rendering extremely large lists.
              final display =
                  (filtered.length > 80) ? filtered.sublist(0, 80) : filtered;

              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: display
                      .map(
                        (p) => _AltCard(
                          key: ValueKey(p.id.isNotEmpty ? p.id : p.alt),
                          alt: p.alt,
                          onTap: () {
                            // Open the same Online Brands page, but using the
                            // /api/online/product-details/brands/ endpoint.
                            //
                            // We pass the backend "key" as `q` (string id from
                            // products-without-groups API). `search=startswith`
                            // matches the backend behavior you confirmed via curl.
                            final key = (p.id.trim().isNotEmpty)
                                ? p.id.trim()
                                : p.alt.trim();

                            context.go(
                              '${R.onlineBrands}/0'
                              '?q=${Uri.encodeComponent(key)}'
                              '&search=startswith',
                            );
                          },
                        ),
                      )
                      .toList(growable: false),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _AltCard extends StatelessWidget {
  final String alt;
  final VoidCallback? onTap;

  const _AltCard({
    super.key,
    required this.alt,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Tooltip(
      message: alt,
      waitDuration: const Duration(milliseconds: 250),
      child: InkWell(
        onTap: onTap,
        canRequestFocus: false,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(minWidth: 120),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: cs.primary.withValues(alpha: .15),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: cs.primary.withValues(alpha: .35)),
          ),
          child: Text(
            alt,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: cs.primary,
                ),
          ),
        ),
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  final String title;
  final String imageUrl;
  final VoidCallback? onTap;

  const _GroupCard({
    required this.title,
    required this.imageUrl,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    // Tooltip gives the hover hint on web/desktop (and long-press on mobile).
    return Tooltip(
      message: title,
      waitDuration: const Duration(milliseconds: 250),
      child: InkWell(
        onTap: onTap,
        canRequestFocus: false,
        borderRadius: BorderRadius.circular(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.of(context).border),
              ),
              clipBehavior: Clip.antiAlias,
              child: CachedNetworkImage(
                imageUrl: imageUrl,
                cacheManager: AppCacheManager.images,
                fit: BoxFit.contain,
                fadeInDuration: Duration.zero,
                fadeOutDuration: Duration.zero,
                placeholder: (context, _) => const Center(
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
                errorWidget: (context, _, __) => const Center(
                  child: Icon(Icons.image_not_supported_outlined),
                ),
              ),
            ),
            const SizedBox(height: 6),

            // Title: single-line, trimmed with "..."
            SizedBox(
              width: 84,
              child: Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Skeleton extends StatelessWidget {
  const _Skeleton();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: List.generate(3, (i) {
        return Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 160,
                height: 16,
                color: cs.surfaceContainerHighest.withValues(alpha: .5),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: List.generate(6, (_) {
                    return Container(
                      width: 68,
                      height: 68,
                      margin: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest.withValues(alpha: .5),
                        borderRadius: BorderRadius.circular(12),
                      ),
                    );
                  }),
                ),
              ),
            ],
          ),
        );
      }),
    );
  }
}

// Home intentionally opts out of scrollbars via [EvolutionScrollBehavior].

// ───────────────────────────── V2 widgets ─────────────────────────────

class _V2Greeting extends StatefulWidget {
  final String name;
  const _V2Greeting({required this.name});

  @override
  State<_V2Greeting> createState() => _V2GreetingState();
}

/// Morning before 12:00, afternoon until 18:00, evening after (device time).
/// A timer fires at the next switch (12:00, 18:00, midnight) so the greeting
/// changes even while Home stays open; nothing runs in between.
class _V2GreetingState extends State<_V2Greeting> {
  Timer? _switch;

  @override
  void initState() {
    super.initState();
    _scheduleNext();
  }

  void _scheduleNext() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final next = [
      today.add(const Duration(hours: 12)),
      today.add(const Duration(hours: 18)),
      today.add(const Duration(days: 1)),
    ].firstWhere((t) => t.isAfter(now));
    _switch?.cancel();
    // +1 s so the hour has really turned when it fires.
    _switch = Timer(next.difference(now) + const Duration(seconds: 1), () {
      if (!mounted) return;
      setState(() {});
      _scheduleNext();
    });
  }

  @override
  void dispose() {
    _switch?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.name;
    final h = DateTime.now().hour;
    final part =
        h < 12 ? 'Good morning' : (h < 18 ? 'Good afternoon' : 'Good evening');
    final n = name.trim();
    final style = Theme.of(context).textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w700,
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
      child: LayoutBuilder(builder: (context, c) {
        final oneLine = n.isEmpty ? part : '$part, $n';
        // Fits on one line: keep it as one. Otherwise greeting on the first
        // line and the name on its own line, never split mid-name.
        final tp = TextPainter(
          text: TextSpan(text: oneLine, style: style),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final fits = tp.width <= c.maxWidth;
        tp.dispose();
        if (n.isEmpty || fits) return Text(oneLine, style: style);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$part,', style: style),
            Text(n, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
          ],
        );
      }),
    );
  }
}

class _V2SectionHeader extends StatelessWidget {
  final String title;
  final String? action;
  final VoidCallback? onAction;
  const _V2SectionHeader({required this.title, this.action, this.onAction});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 16, 6, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
          if (action != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                textStyle:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              child: Text(action!),
            ),
        ],
      ),
    );
  }
}

class _V2Chip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _V2Chip(
      {required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        showCheckmark: false,
        onSelected: (_) => onTap(),
        labelStyle: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: selected ? cs.primary : cs.onSurface,
        ),
        side: BorderSide(
          color:
              selected ? cs.primary.withValues(alpha: .30) : Colors.transparent,
        ),
      ),
    );
  }
}

/// V2 brand tile: soft card, logo on a tinted square, one-line name.
class _V2Tile extends StatelessWidget {
  final String title;
  final String imageUrl;
  final VoidCallback onTap;

  /// Fixed 92 in the sideways rows; the grid passes its computed width.
  final double width;

  /// Small corner mark (e.g. the star on starred brands).
  final IconData? badge;
  const _V2Tile({
    super.key,
    required this.title,
    required this.imageUrl,
    required this.onTap,
    this.width = 92,
    this.badge,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ac = AppColors.of(context);
    return Tooltip(
      message: title,
      waitDuration: const Duration(milliseconds: 250),
      child: Material(
        color: cs.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: ac.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          canRequestFocus: false,
          child: SizedBox(
            width: width,
            height: 102,
            child: Stack(
              children: [
                if (badge != null)
                  Positioned(
                    top: 6,
                    right: 6,
                    child:
                        Icon(badge, size: 15, color: const Color(0xFFF2B53A)),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
                  child: Column(
                    children: [
                      Container(
                        width: 50,
                        height: 50,
                        decoration: BoxDecoration(
                          color: ac.softSurface,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: CachedNetworkImage(
                          imageUrl: imageUrl,
                          cacheManager: AppCacheManager.images,
                          fit: BoxFit.contain,
                          fadeInDuration: Duration.zero,
                          fadeOutDuration: Duration.zero,
                          placeholder: (context, _) => const SizedBox.shrink(),
                          errorWidget: (context, _, __) => Icon(
                            Icons.image_not_supported_outlined,
                            color: ac.muted,
                          ),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// V2 Home: brands the user starred (on the brand page), one tap to their
/// brand page with the brand listed first. Long-press to unstar.
class _V2StarredRow extends ConsumerWidget {
  const _V2StarredRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favs = ref.watch(favoriteBrandsProvider);
    final items = favs.items.where((f) => f.canOpen).toList();
    if (!favs.supported || items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _V2SectionHeader(title: 'Starred'),
        SizedBox(
          height: 112,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final f in items)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Opacity(
                    opacity: f.available ? 1 : .5,
                    child: GestureDetector(
                      onLongPress: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Remove star?'),
                            content: Text(f.label),
                            actions: [
                              TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text('Cancel')),
                              FilledButton(
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: const Text('Remove')),
                            ],
                          ),
                        );
                        if (ok == true) {
                          try {
                            await ref
                                .read(favoriteBrandsProvider.notifier)
                                .toggle(f.brandId);
                          } catch (_) {}
                        }
                      },
                      child: _V2Tile(
                        title: f.label,
                        imageUrl: media.mediaUrl(f.avatar),
                        badge: Icons.star_rounded,
                        onTap: () {
                          ref.read(purchasePrefillProvider.notifier).state =
                              null;
                          context.go(brandPageLink(
                            groupDetailId: f.groupDetailId!,
                            groupSubdetailId: f.groupSubdetailId,
                            brandId: f.brandId,
                          ));
                        },
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// V2 Home top card: available balance in the active currency (with the
/// currency chips to switch it), today's completed sales and profit, a
/// "N processing" pill, and shortcuts to Activity and the Wallet statement.
class _V2BalanceCard extends ConsumerStatefulWidget {
  const _V2BalanceCard();

  @override
  ConsumerState<_V2BalanceCard> createState() => _V2BalanceCardState();
}

class _V2BalanceCardState extends ConsumerState<_V2BalanceCard>
    with TransactionDetailOpener<_V2BalanceCard> {
  /// "N processing" pill: one order opens its popup, several show a short
  /// list to pick from; an older backend without the ids goes to Activity.
  Future<void> _openProcessing(TodaySummary t) async {
    final orders = t.processingOrders;
    if (orders.isEmpty) {
      context.go(R.transactions);
      return;
    }
    if (orders.length == 1) {
      await openTransactionDetail(orders.first.id);
      return;
    }
    final ac = AppColors.of(context);
    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('${t.processing} processing'),
        children: [
          for (final o in orders)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, o.id),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          o.label.isEmpty ? 'Order #${o.id}' : o.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text('#${o.id} · ${o.time}',
                            style: TextStyle(fontSize: 12, color: ac.muted)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  StatusPill(status: o.status, color: ac.pending),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked != null && mounted) await openTransactionDetail(picked);
  }

  @override
  Widget build(BuildContext context) {
    // valueOrNull: a failed balance load (offline, server error) must not
    // throw out of build and blank Home; the card then shows "—".
    final balAsync = ref.watch(currentBalanceProvider);
    final bal = balAsync.valueOrNull;
    final lowLimits = ref.watch(sessionProvider.select((s) => s.lowBalance));
    final active = ref.read(currentBalanceProvider.notifier).activeCurrency;
    final t = ref.watch(todaySummaryProvider);
    final hideProfit =
        ref.watch(sessionProvider.select((s) => s.hideDealerPrice));
    final cs = Theme.of(context).colorScheme;
    final ac = AppColors.of(context);
    final text = Theme.of(context).textTheme;

    String money(num v, String cur) =>
        '$cur ${MoneyFormat.format(v, currencyCode: cur)}';

    final items = bal?.items ?? const [];
    final item =
        items.where((i) => i.currency.toUpperCase() == active).firstOrNull ??
            items.firstOrNull;

    // "Today: 88 sales" then one line per currency, so it never wraps
    // mid-amount on a phone. Profit follows its amount without repeating
    // the currency code.
    final todayLines = <String>[];
    if (t != null) {
      todayLines.add(t.count == 0
          ? 'Today: no sales yet'
          : 'Today: ${t.count} ${t.count == 1 ? 'sale' : 'sales'}');
      for (final c in t.currencies) {
        var line = money(c.customer, c.currency);
        // Admins see their own margin (A Profit); dealers their D Profit.
        final p = c.adminProfit ?? (hideProfit ? null : c.profit);
        if (p != null) {
          line +=
              ' · profit ${MoneyFormat.format(p, currencyCode: c.currency)}';
        }
        todayLines.add(line);
      }
    }

    Widget action(String label, IconData icon, String route) =>
        OutlinedButton.icon(
          onPressed: () => context.go(route),
          icon: Icon(icon, size: 16),
          label: Text(label),
          style: OutlinedButton.styleFrom(
            backgroundColor: cs.surface,
            side: BorderSide(color: ac.border),
            shape: const StadiumBorder(),
            visualDensity: VisualDensity.compact,
          ),
        );

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: ac.softSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cs.primary.withValues(alpha: .18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Available balance',
                        style: text.bodySmall?.copyWith(color: ac.muted)),
                    const SizedBox(height: 2),
                    if (item == null && balAsync.isLoading)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 6),
                        child: SkeletonPulse(
                            child: SkeletonBox(width: 180, height: 22)),
                      )
                    else if (item == null)
                      Text('—',
                          style: text.headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w800))
                    else
                      // Counts to the new figure after a purchase or top-up.
                      CountUpText(
                        key: ValueKey(item.currency),
                        value: item.balance.toDouble(),
                        animateFirst: false,
                        format: (v) => money(v, item.currency),
                        style: text.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                    if (item != null &&
                        lowLimits[item.currency.toUpperCase()] != null &&
                        item.balance < lowLimits[item.currency.toUpperCase()]!)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: ac.pendingBg,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.warning_amber_rounded,
                                  size: 15, color: ac.pending),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  'Low balance · below ${money(lowLimits[item.currency.toUpperCase()]!, item.currency)}',
                                  style: text.bodySmall?.copyWith(
                                      color: ac.pending,
                                      fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (item?.balanceDue != null && item!.balanceDue! > 0)
                      Text(
                        'Due ${money(item.balanceDue!, item.currency)}',
                        style: text.bodySmall?.copyWith(color: ac.pending),
                      ),
                  ],
                ),
              ),
              if (t != null && t.processing > 0)
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => _openProcessing(t),
                  child: StatusPill(
                    status: '${t.processing} processing',
                    color: ac.pending,
                  ),
                ),
            ],
          ),
          const CurrencyCardStrip(
              showBack: false, showNext: false, alignStart: true),
          if (todayLines.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final l in todayLines)
                    Text(l, style: text.bodySmall?.copyWith(color: ac.muted)),
                ],
              ),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              action('Activity', Icons.receipt_long_outlined, R.transactions),
              action('Statement', Icons.account_balance_wallet_outlined,
                  R.accountBalanceHistory),
            ],
          ),
        ],
      ),
    );
  }
}

/// V2 Home, wide screens: the last few orders with live status pills.
/// Tapping one opens the same detail popup as the Transactions page.
class _V2LiveFeed extends ConsumerStatefulWidget {
  const _V2LiveFeed();

  @override
  ConsumerState<_V2LiveFeed> createState() => _V2LiveFeedState();
}

class _V2LiveFeedState extends ConsumerState<_V2LiveFeed>
    with TransactionDetailOpener<_V2LiveFeed> {
  @override
  Widget build(BuildContext context) {
    final items = ref.watch(recentActivityProvider);
    final cs = Theme.of(context).colorScheme;
    final ac = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    final time = DateFormat('HH:mm');

    Color statusColor(String s) {
      final v = s.trim().toLowerCase();
      if (v == 'done' || v == 'accept' || v == 'accepted' || v == 'active') {
        return ac.success;
      }
      if (v == 'wait' || v == 'pending' || v == 'initiated') return ac.pending;
      if (v == 'reconciled') return cs.primary;
      return ac.failed;
    }

    Widget row(TransactionListItem e) {
      final number = e.client.number.trim();
      final sub = [
        if (number.isNotEmpty) number,
        time.format(e.ts.toLocal()),
      ].join(' · ');
      final amount = MoneyFormat.tryParse(e.amounts.customer);
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: cs.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: ac.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => openTransactionDetail(e.id),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          e.context.brandLabel.isEmpty
                              ? 'Order #${e.id}'
                              : e.context.brandLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodyMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        Text(sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodySmall?.copyWith(color: ac.muted)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (amount != null)
                        Text(
                          '${e.currency} ${MoneyFormat.format(amount, currencyCode: e.currency)}',
                          style: text.bodySmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      const SizedBox(height: 3),
                      StatusPill(
                          status: e.status, color: statusColor(e.status)),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(left: BorderSide(color: ac.border)),
      ),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Live activity',
                    style:
                        text.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              ),
              Container(
                width: 7,
                height: 7,
                decoration:
                    BoxDecoration(color: ac.success, shape: BoxShape.circle),
              ),
              const SizedBox(width: 5),
              Text('Live',
                  style: text.bodySmall?.copyWith(
                      color: ac.success, fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 12),
          if (items == null)
            const SkeletonList(rows: 5, padding: EdgeInsets.zero)
          else if (items.isEmpty)
            const EmptyState(
              compact: true,
              icon: Icons.receipt_long_outlined,
              title: 'No orders yet',
              message: 'Orders from the last 7 days show here live.',
            )
          else
            for (final e in items) row(e),
          if (items != null && items.isNotEmpty)
            TextButton(
              onPressed: () => context.go(R.transactions),
              child: const Text('See all activity'),
            ),
        ],
      ),
    );
  }
}
