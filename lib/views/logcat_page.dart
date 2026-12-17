import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/device.dart';
import '../models/logcat.dart';
import '../view_models/logcat_view_model.dart';

const _rowHeight = 34.0;

class LogcatPage extends ConsumerStatefulWidget {
  const LogcatPage({super.key, required this.device, required this.available});
  final AndroidDevice device;
  final bool available;

  @override
  ConsumerState<LogcatPage> createState() => _LogcatPageState();
}

class _LogcatPageState extends ConsumerState<LogcatPage> {
  final _scroll = ScrollController();
  bool _followScheduled = false;

  @override
  void initState() {
    super.initState();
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
    if (_followScheduled) return;
    _followScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _followScheduled = false;
      if (mounted &&
          _scroll.hasClients &&
          ref.read(logcatProvider(widget.device.serial)).autoScroll) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  void _preservePosition(LogcatState previous, LogcatState next) {
    if (!_scroll.hasClients ||
        previous.session.dropped == next.session.dropped ||
        previous.selectedPackage != next.selectedPackage ||
        previous.keyword != next.keyword) {
      return;
    }
    final oldEntries = previous.visibleEntries;
    final oldOffset = _scroll.offset;
    final oldIndex = (oldOffset / _rowHeight).floor();
    if (oldIndex < 0 || oldIndex >= oldEntries.length) return;
    final anchor = oldEntries[oldIndex].id;
    final newIndex = next.visibleEntries.indexWhere(
      (entry) => entry.id == anchor,
    );
    final offset = newIndex < 0
        ? 0.0
        : newIndex * _rowHeight + (oldOffset % _rowHeight);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scroll.hasClients ||
          ref.read(logcatProvider(widget.device.serial)).autoScroll ||
          (_scroll.offset - oldOffset).abs() > _rowHeight) {
        return;
      }
      _scroll.jumpTo(offset.clamp(0.0, _scroll.position.maxScrollExtent));
    });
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

  void _showLog(LogEntry entry, RegExp? pattern) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(entry.tag.isEmpty ? '日志详情' : entry.tag),
      content: SizedBox(
        width: 620,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (entry.time.isNotEmpty)
                Text(
                  '${entry.time}    PID ${entry.pid}    TID ${entry.tid}    ${entry.level}',
                ),
              const SizedBox(height: 14),
              SelectableText.rich(
                _highlight(
                  entry.message,
                  pattern,
                  TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    ),
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = logcatProvider(widget.device.serial);
    final state = ref.watch(provider);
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
    final session = state.session;
    final entries = state.visibleEntries;
    final pattern = state.searchPattern;
    final connected =
        widget.available && widget.device.status == ConnectionStatus.connected;
    final colors = Theme.of(context).colorScheme;
    final app = state.selectedApp;
    final status = switch (session.status) {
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
                onPressed: connected && !session.active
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
                    session.status == LogCaptureStatus.starting ||
                        session.status == LogCaptureStatus.running
                    ? viewModel.stop
                    : null,
                icon: const Icon(Icons.stop_rounded, size: 19),
                label: const Text('停止'),
              ),
              OutlinedButton.icon(
                onPressed: session.entries.isNotEmpty ? viewModel.clear : null,
                icon: const Icon(Icons.clear_all_rounded, size: 20),
                label: const Text('清空'),
              ),
              PopupMenuButton<bool>(
                enabled: session.entries.isNotEmpty,
                tooltip: '导出日志',
                onSelected: (filtered) =>
                    _export(filtered ? entries : session.entries),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: true,
                    enabled: entries.isNotEmpty,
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
                        color: session.entries.isEmpty
                            ? colors.outline
                            : colors.primary,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '导出日志',
                        style: TextStyle(
                          color: session.entries.isEmpty
                              ? colors.outline
                              : colors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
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
                  initialSelection: state.selectedPackage,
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
                    for (final app in state.apps)
                      DropdownMenuEntry(
                        value: app.packageName,
                        label: app.packageName,
                      ),
                  ],
                ),
                if (state.appsLoading)
                  const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                if (state.appsError != null)
                  IconButton(
                    onPressed: connected ? viewModel.refreshApps : null,
                    tooltip: '应用列表读取失败，点击重试：${state.appsError}',
                    icon: const Icon(Icons.refresh_rounded, size: 19),
                  ),
                SizedBox(
                  width: constraints.maxWidth >= 660 ? 232 : 198,
                  child: TextFormField(
                    initialValue: state.keyword,
                    onChanged: viewModel.search,
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: '搜索关键字',
                      prefixIcon: Icon(Icons.search_rounded, size: 20),
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(
                      value: state.autoScroll,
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
          Row(
            children: [
              Icon(
                Icons.circle,
                size: 8,
                color: session.status == LogCaptureStatus.running
                    ? colors.primary
                    : session.status == LogCaptureStatus.failed
                    ? colors.error
                    : colors.outline,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '$status · ${entries.length} / ${session.entries.length} 条',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              if (session.dropped > 0)
                Text(
                  '已淘汰 ${session.dropped} 条',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
          if (session.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Tooltip(
                message: session.error!,
                child: Text(
                  session.error!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.error, fontSize: 12),
                ),
              ),
            ),
          if (app != null && (app.uid == null || session.hasUnattributedUid))
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                '部分日志缺少 UID，使用采集时的进程信息辅助筛选，历史日志可能不完整。',
                style: TextStyle(fontSize: 12),
              ),
            ),
          if (app?.uid != null &&
              state.apps.where((item) => item.uid == app!.uid).length > 1)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                '该应用与其他应用共享 UID，结果可能包含共同日志。',
                style: TextStyle(fontSize: 12),
              ),
            ),
          const SizedBox(height: 10),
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
                    child: entries.isEmpty
                        ? Center(
                            child: Text(
                              session.entries.isNotEmpty
                                  ? '没有匹配的日志'
                                  : session.active
                                  ? '等待日志输出…'
                                  : '点击「开始」采集日志。',
                            ),
                          )
                        : Scrollbar(
                            controller: _scroll,
                            child: NotificationListener<ScrollNotification>(
                              onNotification: (notification) {
                                if (state.autoScroll &&
                                    notification is UserScrollNotification &&
                                    notification.direction ==
                                        ScrollDirection.forward) {
                                  viewModel.setAutoScroll(false);
                                }
                                return false;
                              },
                              child: ListView.builder(
                                key: PageStorageKey(
                                  'log-list-${widget.device.serial}',
                                ),
                                controller: _scroll,
                                itemExtent: _rowHeight,
                                itemCount: entries.length,
                                itemBuilder: (context, index) {
                                  final entry = entries[index];
                                  final style = TextStyle(
                                    fontSize: 12,
                                    fontFamily: 'monospace',
                                    color: _levelColor(colors, entry.level),
                                  );
                                  return InkWell(
                                    onTap: () => _showLog(entry, pattern),
                                    child: Container(
                                      decoration: BoxDecoration(
                                        border: Border(
                                          bottom: BorderSide(
                                            color: Theme.of(
                                              context,
                                            ).dividerColor,
                                            width: 0.5,
                                          ),
                                        ),
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 9,
                                      ),
                                      alignment: Alignment.center,
                                      child: _LogColumns(
                                        time: Text(
                                          entry.time,
                                          style: style,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        pid: Text(
                                          entry.pid?.toString() ?? '',
                                          style: style,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        level: Text(
                                          entry.level,
                                          style: style.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        tag: Text.rich(
                                          _highlight(entry.tag, pattern, style),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        message: Text.rich(
                                          _highlight(
                                            entry.message,
                                            pattern,
                                            style,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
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
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(width: 165, child: time),
      SizedBox(width: 58, child: pid),
      SizedBox(width: 39, child: level),
      SizedBox(width: 110, child: tag),
      const SizedBox(width: 8),
      Expanded(child: message),
    ],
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

TextSpan _highlight(String text, RegExp? pattern, TextStyle style) {
  if (pattern == null) return TextSpan(text: text, style: style);
  final segments = <TextSpan>[];
  var last = 0;
  for (final match in pattern.allMatches(text)) {
    if (match.start > last) {
      segments.add(TextSpan(text: text.substring(last, match.start)));
    }
    segments.add(
      TextSpan(
        text: match[0],
        style: const TextStyle(
          backgroundColor: Color(0xFFFFE29A),
          color: Color(0xFF332711),
        ),
      ),
    );
    last = match.end;
  }
  if (last < text.length) segments.add(TextSpan(text: text.substring(last)));
  return TextSpan(style: style, children: segments);
}
