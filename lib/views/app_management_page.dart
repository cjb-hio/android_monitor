import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/device.dart';
import '../models/installed_app.dart';
import '../view_models/app_management_view_model.dart';

class AppManagementPage extends ConsumerWidget {
  const AppManagementPage({
    super.key,
    required this.device,
    required this.available,
  });

  final AndroidDevice device;
  final bool available;

  void _notice(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _install(
    BuildContext context,
    AppManagementViewModel viewModel,
    int userId,
  ) async {
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'Android APK', extensions: ['apk']),
        ],
      );
      if (file == null || !context.mounted) return;
      viewModel.submit(AppAction.install, file.path, userId);
    } catch (error) {
      _notice(context, '$error');
    }
  }

  Future<void> _operate(
    BuildContext context,
    AppManagementViewModel viewModel,
    AppAction action,
    InstalledApp app,
    int userId,
  ) async {
    if (action == AppAction.uninstall || action == AppAction.clearData) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('${action.label}应用？'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('设备：${device.name} (${device.serial})'),
              const SizedBox(height: 8),
              Text('Android 用户：$userId'),
              const SizedBox(height: 8),
              SelectableText('包名：${app.packageName}'),
              const SizedBox(height: 16),
              Text(
                action == AppAction.clearData
                    ? '此操作会删除该用户的应用数据和缓存。'
                    : '此操作会卸载该用户的应用，并删除应用数据。',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: Text(action.label),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
    }
    try {
      viewModel.submit(action, app.packageName, userId);
    } catch (error) {
      _notice(context, '$error');
    }
  }

  void _versionDetails(
    BuildContext context,
    AppManagementViewModel viewModel,
    InstalledApp app,
  ) {
    final version = viewModel.versionName(app.packageName);
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('应用版本详情'),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(app.packageName),
              const SizedBox(height: 12),
              Text('版本号：${app.versionCode ?? '—'}'),
              const SizedBox(height: 8),
              FutureBuilder<String?>(
                future: version,
                builder: (context, snapshot) => Text(
                  snapshot.connectionState == ConnectionState.waiting
                      ? '版本名称：读取中…'
                      : snapshot.hasError
                      ? '读取失败：${snapshot.error}'
                      : '版本名称：${snapshot.data ?? '—'}',
                ),
              ),
            ],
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
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = appManagementProvider(device.serial);
    final state = ref.watch(provider);
    final viewModel = ref.read(provider.notifier);
    final connected = available && device.status == ConnectionStatus.connected;
    final catalog = state.catalog;
    final userId = catalog.data?.userId;
    final canOperate =
        connected &&
        userId != null &&
        !catalog.loading &&
        catalog.error == null;
    final apps = state.visibleApps;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) => Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: constraints.maxWidth >= 610 ? 228 : 200,
                  child: TextFormField(
                    initialValue: state.query,
                    onChanged: viewModel.search,
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: '搜索包名',
                      prefixIcon: Icon(Icons.search_rounded, size: 20),
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                DropdownButton<AppFilter>(
                  value: state.filter,
                  onChanged: (filter) {
                    if (filter != null) viewModel.filter(filter);
                  },
                  items: const [
                    DropdownMenuItem(
                      value: AppFilter.user,
                      child: Text('用户应用'),
                    ),
                    DropdownMenuItem(
                      value: AppFilter.system,
                      child: Text('系统应用'),
                    ),
                    DropdownMenuItem(value: AppFilter.all, child: Text('全部应用')),
                  ],
                ),
                IconButton(
                  onPressed: connected && !catalog.loading
                      ? viewModel.refresh
                      : null,
                  tooltip: '刷新应用',
                  icon: const Icon(Icons.refresh_rounded),
                ),
                FilledButton.icon(
                  onPressed: canOperate
                      ? () => _install(context, viewModel, userId)
                      : null,
                  icon: const Icon(Icons.add_rounded, size: 19),
                  label: const Text('安装 APK'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (catalog.loading) const LinearProgressIndicator(minHeight: 2),
          if (!connected)
            const Padding(
              padding: EdgeInsets.only(bottom: 9),
              child: Text('设备当前不可用，请检查连接后重试。'),
            ),
          if (catalog.error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: Text(
                '应用列表读取失败：${catalog.error}',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (state.tasks.busy || state.tasks.results.isNotEmpty) ...[
            _TaskPanel(tasks: state.tasks),
            const SizedBox(height: 12),
          ],
          Row(
            children: [
              Text(
                '${apps.length} 个应用',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const Spacer(),
              if (userId != null)
                Text(
                  'Android 用户 $userId',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Card(
              margin: EdgeInsets.zero,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: Theme.of(context).dividerColor),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  Container(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    child: const _AppTableColumns(
                      package: Text(
                        '包名',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      version: Text(
                        '版本号',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      type: Text(
                        '类型',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      actions: Text(
                        '操作',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: apps.isEmpty
                        ? Center(
                            child: Text(
                              catalog.loading
                                  ? '正在读取应用…'
                                  : !connected
                                  ? '等待设备连接'
                                  : catalog.error != null
                                  ? '无法获取应用列表'
                                  : '没有符合条件的应用',
                            ),
                          )
                        : ListView.separated(
                            itemCount: apps.length,
                            separatorBuilder: (_, _) =>
                                const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final app = apps[index];
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 5,
                                ),
                                child: _AppTableColumns(
                                  package: Tooltip(
                                    message: app.packageName,
                                    child: Text(
                                      app.packageName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                  version: app.versionCode == null
                                      ? const Text('—')
                                      : Align(
                                          alignment: Alignment.centerLeft,
                                          child: TextButton(
                                            onPressed: connected
                                                ? () => _versionDetails(
                                                    context,
                                                    viewModel,
                                                    app,
                                                  )
                                                : null,
                                            style: TextButton.styleFrom(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 3,
                                                  ),
                                              minimumSize: const Size(0, 34),
                                            ),
                                            child: Text(
                                              app.versionCode!,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ),
                                  type: Text(app.isSystem ? '系统' : '用户'),
                                  actions: Row(
                                    children: [
                                      TextButton(
                                        onPressed: canOperate
                                            ? () => _operate(
                                                context,
                                                viewModel,
                                                AppAction.launch,
                                                app,
                                                userId,
                                              )
                                            : null,
                                        style: TextButton.styleFrom(
                                          minimumSize: const Size(48, 36),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                          ),
                                        ),
                                        child: const Text('启动'),
                                      ),
                                      TextButton(
                                        onPressed: canOperate
                                            ? () => _operate(
                                                context,
                                                viewModel,
                                                AppAction.stop,
                                                app,
                                                userId,
                                              )
                                            : null,
                                        style: TextButton.styleFrom(
                                          minimumSize: const Size(48, 36),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                          ),
                                        ),
                                        child: const Text('停止'),
                                      ),
                                      PopupMenuButton<AppAction>(
                                        enabled: canOperate,
                                        tooltip: '更多操作',
                                        padding: EdgeInsets.zero,
                                        iconSize: 20,
                                        onSelected: (action) => _operate(
                                          context,
                                          viewModel,
                                          action,
                                          app,
                                          userId!,
                                        ),
                                        itemBuilder: (_) => const [
                                          PopupMenuItem(
                                            value: AppAction.uninstall,
                                            child: Text('卸载'),
                                          ),
                                          PopupMenuItem(
                                            value: AppAction.clearData,
                                            child: Text('清除数据'),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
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

class _AppTableColumns extends StatelessWidget {
  const _AppTableColumns({
    required this.package,
    required this.version,
    required this.type,
    required this.actions,
  });
  final Widget package;
  final Widget version;
  final Widget type;
  final Widget actions;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: package),
      const SizedBox(width: 8),
      SizedBox(width: 82, child: version),
      SizedBox(width: 56, child: type),
      SizedBox(width: 144, child: actions),
    ],
  );
}

class _TaskPanel extends StatelessWidget {
  const _TaskPanel({required this.tasks});
  final AppTaskSnapshot tasks;

  String _label(AppTask task) =>
      '${task.action.label} · ${task.action == AppAction.install ? p.basename(task.target) : task.target}';

  @override
  Widget build(BuildContext context) {
    final active = tasks.active;
    final latest = tasks.results.firstOrNull;
    final colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border.all(color: Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (active != null)
            Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      '${_label(active)} · 执行中',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (tasks.queued > 0) Text('等待 ${tasks.queued} 项'),
                ],
              ),
            ),
          if (latest != null)
            ExpansionTile(
              visualDensity: VisualDensity.compact,
              initiallyExpanded: false,
              leading: Icon(
                latest.error == null
                    ? Icons.check_circle_outline_rounded
                    : Icons.error_outline_rounded,
                size: 19,
                color: latest.error == null ? colors.primary : colors.error,
              ),
              title: Text(
                '${_label(latest.task)} · ${latest.error == null ? '成功' : '失败'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 150),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: tasks.results.length,
                    itemBuilder: (context, index) {
                      final result = tasks.results[index];
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                        child: SelectableText(
                          '${_label(result.task)}\n${result.error ?? '成功'}',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: result.error == null
                                    ? colors.onSurfaceVariant
                                    : colors.error,
                              ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
