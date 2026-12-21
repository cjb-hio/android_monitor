import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show
        RenderAbstractViewport,
        RenderParagraph,
        ScrollDirection,
        SelectAllSelectionEvent,
        SelectedContent,
        SelectionResult,
        SelectParagraphSelectionEvent;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

import '../models/device.dart';
import '../models/logcat.dart';
import '../view_models/logcat_view_model.dart';

typedef _FindSelection = ({int entryId, int occurrence});

class LogcatPage extends ConsumerStatefulWidget {
  const LogcatPage({super.key, required this.device, required this.available});
  final AndroidDevice device;
  final bool available;

  @override
  ConsumerState<LogcatPage> createState() => _LogcatPageState();
}

class _LogcatPageState extends ConsumerState<LogcatPage> {
  final _scroll = ScrollController();
  final _list = ListController();
  final _findController = TextEditingController();
  final _findFocus = FocusNode();
  bool _scrollUpdateScheduled = false;
  bool _findVisible = false;
  _FindSelection? _activeFind;
  BuildContext? _activeTextContext;
  LogcatState? _renderedLogState;

  LogcatState get _state => ref.read(logcatProvider(widget.device.serial));
  LogcatViewModel get _viewModel =>
      ref.read(logcatProvider(widget.device.serial).notifier);

  @override
  void initState() {
    super.initState();
    _findController.text = _state.findKeyword;
    _findVisible = _findController.text.isNotEmpty;
    HardwareKeyboard.instance.addHandler(_handleShortcut);
    _follow();
  }

  void _notice(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
    }
  }

  void _follow() {
    if (_scrollUpdateScheduled) return;
    _scrollUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollUpdateScheduled = false;
      if (!mounted || !_scroll.hasClients || !_state.autoScroll) return;
      final position = _scroll.position;
      if (!position.hasContentDimensions) return;
      final end = position.maxScrollExtent;
      if (end.isFinite && (end - position.pixels).abs() > 1) {
        _scroll.jumpTo(end);
      }
    });
  }

  void _preservePosition(LogcatState previous, LogcatState next) {
    if (_scrollUpdateScheduled ||
        !_scroll.hasClients ||
        !_list.isAttached ||
        previous.session.dropped == next.session.dropped ||
        previous.selectedPackage != next.selectedPackage ||
        previous.keyword != next.keyword) {
      return;
    }
    final range = _list.visibleRange;
    final oldEntries = previous.visibleEntries;
    if (range == null || range.$1 >= oldEntries.length) return;
    final id = oldEntries[range.$1].id;
    _scrollUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollUpdateScheduled = false;
      if (!mounted ||
          !_scroll.hasClients ||
          !_list.isAttached ||
          _state.autoScroll ||
          _scroll.position.isScrollingNotifier.value) {
        return;
      }
      final entries = _state.visibleEntries;
      if (entries.isEmpty) return;
      final index = _entryIndex(entries, id);
      final target = index < 0 ? 0 : index;
      final visible = _list.visibleRange;
      if (visible != null && target >= visible.$1 && target <= visible.$2) {
        return;
      }
      if (target >= _list.numberOfItems) return;
      _list.jumpToItem(index: target, scrollController: _scroll, alignment: 0);
    });
  }

  bool _handleShortcut(KeyEvent event) {
    if (!mounted ||
        event is! KeyDownEvent ||
        ModalRoute.of(context)?.isCurrent != true ||
        DefaultTabController.maybeOf(context)?.index != 2) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.keyF &&
        (keyboard.isControlPressed || keyboard.isMetaPressed) &&
        !keyboard.isAltPressed) {
      _openFind();
      return true;
    }
    if (!_findVisible) return false;
    if (key == LogicalKeyboardKey.f3) {
      _navigateFind(keyboard.isShiftPressed ? -1 : 1);
      return true;
    }
    if (key == LogicalKeyboardKey.escape) {
      _closeFind();
      return true;
    }
    return false;
  }

  void _openFind() {
    if (_state.autoScroll) _viewModel.setAutoScroll(false);
    void focusSearch() {
      _findFocus.requestFocus();
      _findController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _findController.text.length,
      );
    }

    if (_findVisible) {
      focusSearch();
      return;
    }
    setState(() => _findVisible = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _findVisible) focusSearch();
    });
  }

  void _closeFind() {
    _findFocus.unfocus();
    _findController.clear();
    _viewModel.find('');
    setState(() {
      _findVisible = false;
      _activeFind = null;
      _activeTextContext = null;
    });
  }

  LogFindRow? _activeRow(LogcatState state) {
    final selected = _activeFind;
    if (selected == null) return null;
    return state.findRows
        .where(
          (row) =>
              row.entryId == selected.entryId &&
              selected.occurrence < row.tagCount + row.messageCount,
        )
        .firstOrNull;
  }

  int? _activeOrdinal(LogcatState state) {
    final row = _activeRow(state);
    return row == null ? null : row.firstMatch + _activeFind!.occurrence;
  }

  void _findChanged(String keyword) {
    _viewModel.find(keyword);
    if (_state.findCount > 0) {
      _selectFind(0);
    } else {
      setState(() {
        _activeFind = null;
        _activeTextContext = null;
      });
    }
  }

  void _navigateFind(int direction) {
    final state = _state;
    final count = state.findCount;
    if (count == 0) return;
    final current = _activeOrdinal(state);
    final next = current == null
        ? (direction > 0 ? 0 : count - 1)
        : (current + direction) % count;
    _selectFind(next);
  }

  void _selectFind(int ordinal) {
    final state = _state;
    final row = state.findRows.lastWhere((row) => row.firstMatch <= ordinal);
    final selected = (
      entryId: row.entryId,
      occurrence: ordinal - row.firstMatch,
    );
    setState(() {
      _activeFind = selected;
      _activeTextContext = null;
    });
    if (state.autoScroll) _viewModel.setAutoScroll(false);
    _revealFind(selected, state.findKeyword);
  }

  Future<void> _revealFind(_FindSelection selected, String keyword) async {
    bool isCurrent() =>
        mounted &&
        _findVisible &&
        _activeFind == selected &&
        _state.findKeyword == keyword;
    await WidgetsBinding.instance.endOfFrame;
    if (!isCurrent() || !_scroll.hasClients || !_list.isAttached) return;
    final row = _activeRow(_state);
    if (row == null || row.rowIndex >= _list.numberOfItems) return;
    // If the target is already laid out, reveal the exact occurrence.
    if (_revealFindText(row, selected)) return;
    _list.jumpToItem(
      index: row.rowIndex,
      scrollController: _scroll,
      alignment: 0,
    );
    await WidgetsBinding.instance.endOfFrame;
    if (!isCurrent() || !_scroll.hasClients || !_list.isAttached) return;
    final updated = _activeRow(_state);
    if (updated != null) _revealFindText(updated, selected);
  }

  bool _revealFindText(LogFindRow row, _FindSelection selected) {
    final visible = _list.visibleRange;
    if (visible == null ||
        row.rowIndex < visible.$1 ||
        row.rowIndex > visible.$2) {
      return false;
    }
    final textContext = _activeTextContext;
    if (textContext == null || !textContext.mounted) return false;
    final paragraph = textContext.findRenderObject();
    if (paragraph is! RenderParagraph ||
        !paragraph.hasSize ||
        !paragraph.attached) {
      return false;
    }
    final state = _state;
    final pattern = state.findPattern;
    if (pattern == null) return false;
    final entry = state.visibleEntries[row.rowIndex];
    final inTag = selected.occurrence < row.tagCount;
    final index = inTag
        ? selected.occurrence
        : selected.occurrence - row.tagCount;
    final text = inTag ? entry.tag : entry.message;
    final match = pattern.allMatches(text).elementAtOrNull(index);
    if (match == null) return false;
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: match.start, extentOffset: match.end),
    );
    if (boxes.isEmpty) return false;
    final viewport = RenderAbstractViewport.of(paragraph);
    final offset = viewport
        .getOffsetToReveal(paragraph, 0.5, rect: boxes.first.toRect())
        .offset;
    if (!offset.isFinite) return false;
    _scroll.jumpTo(
      offset.clamp(
        _scroll.position.minScrollExtent,
        _scroll.position.maxScrollExtent,
      ),
    );
    return true;
  }

  Widget _logText(
    String text,
    RegExp? pattern,
    TextStyle style, {
    int? activeIndex,
  }) => MouseRegion(
    cursor: SystemMouseCursors.text,
    child: Builder(
      builder: (context) {
        if (activeIndex != null) _activeTextContext = context;
        return RichText(
          text: _highlight(
            text,
            pattern,
            DefaultTextStyle.of(context).style.merge(style),
            activeIndex: activeIndex,
          ),
          textScaler: MediaQuery.textScalerOf(context),
          selectionRegistrar: SelectionContainer.maybeOf(context),
          selectionColor:
              DefaultSelectionStyle.of(context).selectionColor ??
              Theme.of(context).colorScheme.primary.withValues(alpha: 0.25),
        );
      },
    ),
  );

  int _entryIndex(List<LogEntry> entries, int id) {
    var low = 0;
    var high = entries.length - 1;
    while (low <= high) {
      final middle = (low + high) ~/ 2;
      final entryId = entries[middle].id;
      if (entryId == id) return middle;
      if (entryId < id) {
        low = middle + 1;
      } else {
        high = middle - 1;
      }
    }
    return -1;
  }

  void _syncLogExtents(LogcatState state) {
    final previous = _renderedLogState;
    _renderedLogState = state;
    final entries = state.visibleEntries;
    if (previous == null ||
        entries.isEmpty ||
        !_list.isAttached ||
        _list.isLocked) {
      return;
    }
    final before = previous.visibleEntries;
    if (identical(before, entries) || before.isEmpty) return;
    if (previous.keyword != state.keyword ||
        previous.selectedPackage != state.selectedPackage ||
        previous.selectedApp != state.selectedApp ||
        _list.numberOfItems != before.length) {
      _list.invalidateAllExtents();
      return;
    }
    if (before.first.id == entries.first.id) return;

    // Once the rolling buffer evicts old records, cached heights move with
    // the surviving entries rather than staying at their previous indices.
    final removed = _entryIndex(before, entries.first.id);
    if (removed < 0 || removed > 64) {
      _list.invalidateAllExtents();
      return;
    }
    for (var i = 0; i < removed; i++) {
      _list.removeItem(0);
    }
  }

  Future<void> _export(List<LogEntry> entries) async {
    if (entries.isEmpty) return;
    try {
      final serial = widget.device.serial.replaceAll(
        RegExp(r'[^a-zA-Z0-9._-]'),
        '_',
      );
      final time = DateTime.now().toIso8601String().replaceAll(
        RegExp(r'[:.]'),
        '-',
      );
      final location = await getSaveLocation(
        suggestedName: 'logcat-$serial-$time.log',
        acceptedTypeGroups: const [
          XTypeGroup(label: '日志文件', extensions: ['log']),
        ],
      );
      if (location == null) return;
      await LogcatViewModel.export(location.path, entries);
      _notice('已导出 ${entries.length} 条日志。');
    } catch (error) {
      _notice('日志导出失败：$error');
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleShortcut);
    _findController.dispose();
    _findFocus.dispose();
    _list.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = logcatProvider(widget.device.serial);
    final controls = ref.watch(
      provider.select(
        (state) => (
          status: state.session.status,
          active: state.session.active,
          error: state.session.error,
          hasEntries: state.session.entries.isNotEmpty,
          hasVisibleEntries: state.visibleEntries.isNotEmpty,
          hasUnattributedUid: state.session.hasUnattributedUid,
          selectedApp: state.selectedApp,
          selectedPackage: state.selectedPackage,
          apps: state.apps,
          appsLoading: state.appsLoading,
          appsError: state.appsError,
          keyword: state.keyword,
          autoScroll: state.autoScroll,
        ),
      ),
    );
    final viewModel = ref.read(provider.notifier);
    ref.listen(provider, (previous, next) {
      if (next.autoScroll) {
        if (previous == null ||
            !identical(previous.session.entries, next.session.entries) ||
            previous.keyword != next.keyword ||
            previous.selectedPackage != next.selectedPackage ||
            !previous.autoScroll) {
          _follow();
        }
      } else if (previous != null) {
        _preservePosition(previous, next);
      }
    });
    final connected =
        widget.available && widget.device.status == ConnectionStatus.connected;
    final colors = Theme.of(context).colorScheme;
    final app = controls.selectedApp;
    final status = switch (controls.status) {
      LogCaptureStatus.idle => '等待开始采集',
      LogCaptureStatus.starting => '正在启动',
      LogCaptureStatus.running => '正在采集',
      LogCaptureStatus.stopping => '正在停止',
      LogCaptureStatus.stopped => '已停止',
      LogCaptureStatus.disconnected => '设备已断开',
      LogCaptureStatus.failed => '采集失败',
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 9,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: connected && !controls.active
                    ? () {
                        try {
                          viewModel.start(widget.device);
                        } catch (error) {
                          _notice('$error');
                        }
                      }
                    : null,
                icon: const Icon(Icons.play_arrow_rounded, size: 19),
                label: const Text('开始'),
              ),
              OutlinedButton.icon(
                onPressed:
                    controls.status == LogCaptureStatus.starting ||
                        controls.status == LogCaptureStatus.running
                    ? viewModel.stop
                    : null,
                icon: const Icon(Icons.stop_rounded, size: 19),
                label: const Text('停止'),
              ),
              OutlinedButton.icon(
                onPressed: controls.hasEntries ? viewModel.clear : null,
                icon: const Icon(Icons.clear_all_rounded, size: 20),
                label: const Text('清空'),
              ),
              PopupMenuButton<bool>(
                enabled: controls.hasEntries,
                tooltip: '导出日志',
                onSelected: (filtered) {
                  final current = _state;
                  _export(
                    filtered ? current.visibleEntries : current.session.entries,
                  );
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: true,
                    enabled: controls.hasVisibleEntries,
                    child: const Text('导出当前筛选结果'),
                  ),
                  const PopupMenuItem(value: false, child: Text('导出全部缓存日志')),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 11,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.download_rounded,
                        size: 19,
                        color: !controls.hasEntries
                            ? colors.outline
                            : colors.primary,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '导出日志',
                        style: TextStyle(
                          color: !controls.hasEntries
                              ? colors.outline
                              : colors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: _openFind,
                icon: const Icon(Icons.search_rounded, size: 19),
                label: const Text('查找'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) => Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DropdownMenu<String>(
                  width: constraints.maxWidth >= 660 ? 235 : 210,
                  menuHeight: 320,
                  initialSelection: controls.selectedPackage,
                  enableFilter: true,
                  enableSearch: true,
                  requestFocusOnTap: true,
                  label: const Text('应用筛选'),
                  inputDecorationTheme: const InputDecorationTheme(
                    isDense: true,
                  ),
                  onSelected: (value) {
                    if (value != null) viewModel.selectApp(value);
                  },
                  dropdownMenuEntries: [
                    const DropdownMenuEntry(value: '', label: '全部应用'),
                    for (final app in controls.apps)
                      DropdownMenuEntry(
                        value: app.packageName,
                        label: app.packageName,
                      ),
                  ],
                ),
                if (controls.appsLoading)
                  const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                if (controls.appsError != null)
                  IconButton(
                    onPressed: connected ? viewModel.refreshApps : null,
                    tooltip: '应用列表读取失败，点击重试：${controls.appsError}',
                    icon: const Icon(Icons.refresh_rounded, size: 19),
                  ),
                SizedBox(
                  width: constraints.maxWidth >= 660 ? 232 : 198,
                  child: TextFormField(
                    initialValue: controls.keyword,
                    onChanged: viewModel.search,
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: '过滤关键字',
                      prefixIcon: Icon(Icons.search_rounded, size: 20),
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(
                      value: controls.autoScroll,
                      onChanged: viewModel.setAutoScroll,
                    ),
                    const SizedBox(width: 5),
                    const Text('自动滚动'),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Consumer(
            builder: (context, ref, _) {
              final counts = ref.watch(
                provider.select(
                  (state) => (
                    visible: state.visibleEntries.length,
                    total: state.session.entries.length,
                    dropped: state.session.dropped,
                  ),
                ),
              );
              return Row(
                children: [
                  Icon(
                    Icons.circle,
                    size: 8,
                    color: controls.status == LogCaptureStatus.running
                        ? colors.primary
                        : controls.status == LogCaptureStatus.failed
                        ? colors.error
                        : colors.outline,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      '$status · ${counts.visible} / ${counts.total} 条',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  if (counts.dropped > 0)
                    Text(
                      '已淘汰 ${counts.dropped} 条',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              );
            },
          ),
          if (controls.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Tooltip(
                message: controls.error!,
                child: Text(
                  controls.error!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.error, fontSize: 12),
                ),
              ),
            ),
          if (app != null && (app.uid == null || controls.hasUnattributedUid))
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                '部分日志缺少 UID，使用采集时的进程信息辅助筛选，历史日志可能不完整。',
                style: TextStyle(fontSize: 12),
              ),
            ),
          if (app?.uid != null &&
              controls.apps.where((item) => item.uid == app!.uid).length > 1)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                '该应用与其他应用共享 UID，结果可能包含共同日志。',
                style: TextStyle(fontSize: 12),
              ),
            ),
          const SizedBox(height: 10),
          if (_findVisible) ...[
            Consumer(
              builder: (context, ref, _) {
                final state = ref.watch(provider);
                return _FindBar(
                  controller: _findController,
                  focus: _findFocus,
                  count: state.findCount,
                  active: _activeOrdinal(state),
                  onChanged: _findChanged,
                  onPrevious: () => _navigateFind(-1),
                  onNext: () => _navigateFind(1),
                  onClose: _closeFind,
                );
              },
            ),
            const SizedBox(height: 8),
          ],
          Expanded(
            child: Card(
              elevation: 0,
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
                side: BorderSide(color: Theme.of(context).dividerColor),
              ),
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 10,
                    ),
                    color: colors.surfaceContainerLow,
                    child: const _LogColumns(
                      time: Text('时间'),
                      pid: Text('PID'),
                      level: Text('级别'),
                      tag: Text('Tag'),
                      message: Text('日志内容'),
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: Consumer(
                      builder: (context, ref, _) => _buildLogList(
                        context,
                        ref.watch(provider),
                        viewModel,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLogList(
    BuildContext context,
    LogcatState state,
    LogcatViewModel viewModel,
  ) {
    _syncLogExtents(state);
    final session = state.session;
    final entries = state.visibleEntries;
    final pattern = state.findPattern ?? state.searchPattern;
    final findRow = _activeRow(state);
    final colors = Theme.of(context).colorScheme;
    return entries.isEmpty
        ? Center(
            child: Text(
              session.entries.isNotEmpty
                  ? '没有匹配的日志'
                  : session.active
                  ? '等待日志输出…'
                  : '点击「开始」采集日志。',
            ),
          )
        : SelectionArea(
            onSelectionChanged: (content) {
              if (content != null &&
                  content.plainText.isNotEmpty &&
                  _state.autoScroll) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _state.autoScroll) {
                    viewModel.setAutoScroll(false);
                  }
                });
                WidgetsBinding.instance.ensureVisualUpdate();
              }
            },
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: (notification) {
                if (_state.autoScroll && notification.metrics.extentAfter > 1) {
                  _follow();
                  WidgetsBinding.instance.ensureVisualUpdate();
                }
                return false;
              },
              child: Scrollbar(
                controller: _scroll,
                child: NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    if (_state.autoScroll &&
                        notification is UserScrollNotification &&
                        notification.direction == ScrollDirection.forward) {
                      viewModel.setAutoScroll(false);
                    }
                    return false;
                  },
                  child: SuperListView.builder(
                    key: PageStorageKey('log-list-${widget.device.serial}'),
                    controller: _scroll,
                    listController: _list,
                    itemCount: entries.length,
                    cacheExtent: 150,
                    delayPopulatingCacheArea: true,
                    findChildIndexCallback: (key) {
                      if (key is! ValueKey<int>) return null;
                      final index = _entryIndex(entries, key.value);
                      return index < 0 ? null : index;
                    },
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      final style = TextStyle(
                        fontSize: 12,
                        fontFamily: 'monospace',
                        color: _levelColor(colors, entry.level),
                      );
                      final active = findRow?.entryId == entry.id
                          ? _activeFind?.occurrence
                          : null;
                      final tagIndex =
                          active != null && active < findRow!.tagCount
                          ? active
                          : null;
                      final messageIndex =
                          active != null && active >= findRow!.tagCount
                          ? active - findRow.tagCount
                          : null;
                      return _LogRowSelection(
                        key: ValueKey(entry.id),
                        child: Container(
                          decoration: BoxDecoration(
                            color: active == null
                                ? null
                                : colors.primaryContainer.withValues(
                                    alpha: 0.35,
                                  ),
                            border: Border(
                              bottom: BorderSide(
                                color: Theme.of(context).dividerColor,
                                width: 0.5,
                              ),
                            ),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 7,
                          ),
                          child: _LogColumns(
                            time: Text(entry.time, style: style),
                            pid: Text(
                              entry.pid?.toString() ?? '',
                              style: style,
                            ),
                            level: Text(
                              entry.level,
                              style: style.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            tag: _logText(
                              entry.tag,
                              pattern,
                              style,
                              activeIndex: tagIndex,
                            ),
                            message: _logText(
                              entry.message,
                              pattern,
                              style,
                              activeIndex: messageIndex,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          );
  }
}

class _FindBar extends StatelessWidget {
  const _FindBar({
    required this.controller,
    required this.focus,
    required this.count,
    required this.active,
    required this.onChanged,
    required this.onPrevious,
    required this.onNext,
    required this.onClose,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final int count;
  final int? active;
  final ValueChanged<String> onChanged;
  final VoidCallback onPrevious, onNext, onClose;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.enter, shift: true):
                onPrevious,
          },
          child: TextField(
            controller: controller,
            focusNode: focus,
            onChanged: onChanged,
            onEditingComplete: () {},
            onSubmitted: (_) {
              if (HardwareKeyboard.instance.isShiftPressed) {
                onPrevious();
              } else {
                onNext();
              }
            },
            decoration: const InputDecoration(
              isDense: true,
              hintText: '在日志中查找',
              prefixIcon: Icon(Icons.search_rounded, size: 20),
              border: OutlineInputBorder(),
            ),
          ),
        ),
      ),
      const SizedBox(width: 8),
      Text('${active == null ? 0 : active! + 1} / $count'),
      IconButton(
        tooltip: '上一个（Shift+Enter）',
        onPressed: count == 0 ? null : onPrevious,
        icon: const Icon(Icons.keyboard_arrow_up_rounded),
      ),
      IconButton(
        tooltip: '下一个（Enter）',
        onPressed: count == 0 ? null : onNext,
        icon: const Icon(Icons.keyboard_arrow_down_rounded),
      ),
      IconButton(
        tooltip: '关闭查找（Esc）',
        onPressed: onClose,
        icon: const Icon(Icons.close_rounded),
      ),
    ],
  );
}

// Flutter concatenates selected text fragments without separators. Grouping
// each row preserves the field order even when its message wraps.
class _LogRowSelection extends StatefulWidget {
  const _LogRowSelection({super.key, required this.child});

  final Widget child;

  @override
  State<_LogRowSelection> createState() => _LogRowSelectionState();
}

class _LogRowSelectionState extends State<_LogRowSelection> {
  final _delegate = _LogRowSelectionDelegate();

  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SelectionContainer(delegate: _delegate, child: widget.child);
}

class _LogRowSelectionDelegate extends StaticSelectionContainerDelegate {
  @override
  SelectionResult handleSelectParagraph(SelectParagraphSelectionEvent event) =>
      handleSelectAll(const SelectAllSelectionEvent());

  @override
  SelectedContent? getSelectedContent() {
    final fields = [
      for (final selectable in selectables)
        if (selectable.getSelectedContent()?.plainText case final String text)
          if (text.isNotEmpty) text,
    ];
    if (fields.isEmpty) return null;
    final last = selectables
        .where((child) => child.contentLength > 0)
        .lastOrNull;
    final range = last?.getSelection();
    final reachesEnd =
        range != null &&
        (range.startOffset == last!.contentLength ||
            range.endOffset == last.contentLength);
    return SelectedContent(
      plainText: '${fields.join(' ')}${reachesEnd ? '\n' : ''}',
    );
  }
}

class _LogColumns extends StatelessWidget {
  const _LogColumns({
    required this.time,
    required this.pid,
    required this.level,
    required this.tag,
    required this.message,
  });
  final Widget time, pid, level, tag, message;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final compact = constraints.maxWidth < 560;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: compact ? 112 : 165, child: time),
          SizedBox(width: compact ? 45 : 58, child: pid),
          SizedBox(width: compact ? 30 : 39, child: level),
          SizedBox(width: compact ? 75 : 110, child: tag),
          const SizedBox(width: 8),
          Expanded(child: message),
        ],
      );
    },
  );
}

Color _levelColor(ColorScheme colors, String level) => switch (level) {
  'V' => colors.outline,
  'D' => const Color(0xFF376B9C),
  'I' => const Color(0xFF19775C),
  'W' => const Color(0xFFA06412),
  'E' || 'F' || 'A' => colors.error,
  _ => colors.onSurface,
};

TextSpan _highlight(
  String text,
  RegExp? pattern,
  TextStyle style, {
  int? activeIndex,
}) {
  if (pattern == null) return TextSpan(text: text, style: style);
  final segments = <TextSpan>[];
  var last = 0;
  var index = 0;
  for (final match in pattern.allMatches(text)) {
    if (match.start > last) {
      segments.add(TextSpan(text: text.substring(last, match.start)));
    }
    segments.add(
      TextSpan(
        text: match[0],
        style: TextStyle(
          backgroundColor: index == activeIndex
              ? const Color(0xFFF2A945)
              : const Color(0xFFFFE29A),
          color: const Color(0xFF332711),
        ),
      ),
    );
    last = match.end;
    index++;
  }
  if (last < text.length) segments.add(TextSpan(text: text.substring(last)));
  return TextSpan(style: style, children: segments);
}
