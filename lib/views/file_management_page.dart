import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/device.dart';
import '../models/device_file.dart';
import '../view_models/file_management_view_model.dart';

class FileManagementPage extends ConsumerStatefulWidget {
  const FileManagementPage({
    super.key,
    required this.device,
    required this.available,
  });

  final AndroidDevice device;
  final bool available;

  @override
  ConsumerState<FileManagementPage> createState() => _FileManagementPageState();
}

class _FileManagementPageState extends ConsumerState<FileManagementPage> {
  late final TextEditingController _path;

  FileManagementViewModel get _viewModel =>
      ref.read(fileManagementProvider(widget.device.serial).notifier);

  @override
  void initState() {
    super.initState();
    _path = TextEditingController(
      text: ref
          .read(fileManagementProvider(widget.device.serial))
          .directory
          .path,
    );
  }

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _run(FutureOr<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      _notice('$error');
    }
  }

  Future<bool> _confirmOverwrite(FileTask task) async {
    if (task.targetMetadata == null) return true;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('覆盖现有文件？'),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('设备：${widget.device.name} (${widget.device.serial})'),
                  const SizedBox(height: 8),
                  const Text('目标文件：'),
                  SelectableText(task.target),
                  const SizedBox(height: 12),
                  const Text('传输校验成功后，目标文件将被替换。'),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('覆盖'),
              ),
            ],
          ),
        ) ==
        true;
  }

  Future<void> _upload(String directory) => _run(() async {
    final selected = await openFile();
    if (selected == null || !mounted) return;
    final task = await _viewModel.prepareUpload(selected.path, directory);
    if (!mounted) return;
    if (!await _confirmOverwrite(task) || !mounted) return;
    _viewModel.submit(task, overwrite: task.targetMetadata != null);
  });

  String _suggestedName(String name) {
    if (Platform.isWindows &&
        (RegExp(r'[<>:"/\\|?*\x00-\x1f]').hasMatch(name) ||
            RegExp(
              r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)',
              caseSensitive: false,
            ).hasMatch(name) ||
            name.endsWith('.') ||
            name.endsWith(' '))) {
      _notice('设备文件名在本机不可用，请在保存时指定其他名称。');
      return 'download';
    }
    return name;
  }

  Future<void> _download(DeviceFile file) => _run(() async {
    final location = await getSaveLocation(
      suggestedName: _suggestedName(file.name),
    );
    if (location == null || !mounted) return;
    final task = await _viewModel.prepareDownload(file, location.path);
    if (!mounted) return;
    if (!await _confirmOverwrite(task) || !mounted) return;
    _viewModel.submit(task, overwrite: task.targetMetadata != null);
  });

  Future<String?> _nameDialog(
    String title,
    String path, {
    String initialName = '',
  }) async {
    var name = initialName;
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('设备：${widget.device.name} (${widget.device.serial})'),
              const SizedBox(height: 8),
              SelectableText(path),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: initialName,
                onChanged: (value) => name = value,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '名称',
                  border: OutlineInputBorder(),
                ),
                onFieldSubmitted: (value) => Navigator.pop(context, value),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, name),
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  Future<void> _mkdir(String directory) => _run(() async {
    final name = await _nameDialog('新建目录', directory);
    if (name != null && mounted) _viewModel.mkdir(directory, name);
  });

  Future<void> _rename(DeviceFile file) => _run(() async {
    final name = await _nameDialog('重命名', file.path, initialName: file.name);
    if (name != null && mounted) _viewModel.rename(file, name);
  });

  Future<void> _delete(DeviceFile file) => _run(() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除文件或目录？'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('设备：${widget.device.name} (${widget.device.serial})'),
              const SizedBox(height: 8),
              SelectableText(file.path),
              const SizedBox(height: 12),
              Text(
                file.metadata.type == DeviceFileType.directory
                    ? '仅支持删除空目录，此操作无法恢复。'
                    : '此操作无法恢复。',
              ),
            ],
          ),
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
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) _viewModel.delete(file);
  });

  void _navigate(String path) =>
      unawaited(_run(() => _viewModel.navigate(path)));

  @override
  Widget build(BuildContext context) {
    final provider = fileManagementProvider(widget.device.serial);
    final state = ref.watch(provider);
    ref.listen(provider.select((value) => value.directory.path), (_, current) {
      _path.value = TextEditingValue(
        text: current,
        selection: TextSelection.collapsed(offset: current.length),
      );
    });
    final directory = state.directory;
    final connected =
        widget.available && widget.device.status == ConnectionStatus.connected;
    final canOperate =
        connected &&
        directory.loaded &&
        !directory.loading &&
        directory.error == null;
    final colors = Theme.of(context).colorScheme;
    final entries = state.visibleEntries;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: '返回上一级',
                onPressed: connected && directory.path != '/'
                    ? () => _run(_viewModel.up)
                    : null,
                icon: const Icon(Icons.arrow_upward_rounded),
              ),
              IconButton(
                tooltip: '刷新目录',
                onPressed: connected ? () => _run(_viewModel.refresh) : null,
                icon: const Icon(Icons.refresh_rounded),
              ),
              IconButton(
                tooltip: '共享存储',
                onPressed: connected ? () => _navigate('/sdcard') : null,
                icon: const Icon(Icons.smartphone_rounded),
              ),
              IconButton(
                tooltip: '根目录',
                onPressed: connected ? () => _navigate('/') : null,
                icon: const Icon(Icons.folder_open_rounded),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _path,
                  enabled: connected,
                  onSubmitted: _navigate,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: 'Android 绝对路径',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              IconButton(
                tooltip: '转到路径',
                onPressed: connected ? () => _navigate(_path.text) : null,
                icon: const Icon(Icons.arrow_forward_rounded),
              ),
            ],
          ),
          SizedBox(
            height: 34,
            child: _Breadcrumbs(
              path: directory.path,
              onSelect: connected ? _navigate : null,
            ),
          ),
          Wrap(
            spacing: 9,
            runSpacing: 9,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 190,
                child: TextFormField(
                  initialValue: state.query,
                  onChanged: _viewModel.search,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: '搜索当前目录',
                    prefixIcon: Icon(Icons.search_rounded, size: 20),
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              DropdownButton<FileSort>(
                value: state.sort,
                underline: const SizedBox.shrink(),
                items: [
                  for (final sort in FileSort.values)
                    DropdownMenuItem(value: sort, child: Text(sort.label)),
                ],
                onChanged: (sort) {
                  if (sort != null) _viewModel.sortBy(sort);
                },
              ),
              IconButton(
                tooltip: state.ascending ? '升序（点击改为降序）' : '降序（点击改为升序）',
                onPressed: _viewModel.toggleSortDirection,
                icon: Icon(
                  state.ascending ? Icons.arrow_upward : Icons.arrow_downward,
                  size: 20,
                ),
              ),
              FilledButton.icon(
                onPressed: canOperate ? () => _upload(directory.path) : null,
                icon: const Icon(Icons.upload_file_outlined, size: 19),
                label: const Text('上传文件'),
              ),
              OutlinedButton.icon(
                onPressed: canOperate ? () => _mkdir(directory.path) : null,
                icon: const Icon(Icons.create_new_folder_outlined, size: 19),
                label: const Text('新建目录'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (!connected || directory.error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 18,
                    color: colors.error,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: SelectableText(
                      !connected
                          ? '设备当前不可用，等待设备连接。可查看已有文件任务。'
                          : '读取目录失败：${directory.error}',
                      style: TextStyle(color: colors.error),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: Theme.of(context).dividerColor),
                borderRadius: BorderRadius.circular(8),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 620;
                  return Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerLow,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(8),
                          ),
                        ),
                        child: _FileColumns(
                          compact: compact,
                          name: const Text(
                            '名称',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          type: const Text('类型'),
                          size: const Text('大小'),
                          modified: const Text('修改时间'),
                          actions: const Text('操作'),
                        ),
                      ),
                      if (directory.loading)
                        const LinearProgressIndicator(minHeight: 2)
                      else
                        const Divider(height: 1),
                      Expanded(
                        child: entries.isEmpty
                            ? Center(
                                child: Text(
                                  directory.loading
                                      ? '正在读取目录…'
                                      : !connected
                                      ? '等待设备连接'
                                      : directory.error != null
                                      ? '无法读取目录'
                                      : !directory.loaded
                                      ? '正在等待目录加载'
                                      : state.query.isNotEmpty
                                      ? '没有符合条件的文件'
                                      : '此目录为空',
                                ),
                              )
                            : ListView.separated(
                                itemCount: entries.length,
                                separatorBuilder: (_, _) =>
                                    const Divider(height: 1),
                                itemBuilder: (context, index) {
                                  final file = entries[index];
                                  final navigable =
                                      file.metadata.type ==
                                          DeviceFileType.directory ||
                                      file.directoryLink;
                                  return _FileRow(
                                    file: file,
                                    compact: compact,
                                    onOpen: connected && navigable
                                        ? () => _navigate(file.path)
                                        : null,
                                    onDownload:
                                        canOperate &&
                                            file.metadata.type ==
                                                DeviceFileType.file
                                        ? () => _download(file)
                                        : null,
                                    onRename:
                                        canOperate &&
                                            (file.metadata.type ==
                                                    DeviceFileType.directory ||
                                                file.metadata.type ==
                                                    DeviceFileType.file)
                                        ? () => _rename(file)
                                        : null,
                                    onDelete:
                                        canOperate &&
                                            (file.metadata.type ==
                                                    DeviceFileType.directory ||
                                                file.metadata.type ==
                                                    DeviceFileType.file)
                                        ? () => _delete(file)
                                        : null,
                                  );
                                },
                              ),
                      ),
                      const Divider(height: 1),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '${entries.length} 项${entries.length == directory.entries.length ? '' : ' / ${directory.entries.length} 项'}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
          if (state.tasks.active != null ||
              state.tasks.queued.isNotEmpty ||
              state.tasks.results.isNotEmpty) ...[
            const SizedBox(height: 10),
            _FileTaskPanel(tasks: state.tasks, onCancel: _viewModel.cancel),
          ],
        ],
      ),
    );
  }
}

class _Breadcrumbs extends StatelessWidget {
  const _Breadcrumbs({required this.path, required this.onSelect});
  final String path;
  final ValueChanged<String>? onSelect;

  @override
  Widget build(BuildContext context) {
    final segments = p.posix.split(path);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < segments.length; i++) ...[
            if (i > 0) const Icon(Icons.chevron_right_rounded, size: 16),
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                minimumSize: const Size(20, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: onSelect == null
                  ? null
                  : () => onSelect!(p.posix.joinAll(segments.take(i + 1))),
              child: Text(segments[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _FileColumns extends StatelessWidget {
  const _FileColumns({
    required this.compact,
    required this.name,
    required this.type,
    required this.size,
    required this.modified,
    required this.actions,
  });
  final bool compact;
  final Widget name, type, size, modified, actions;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: name),
      if (!compact) ...[
        const SizedBox(width: 8),
        SizedBox(width: 76, child: type),
        SizedBox(width: 77, child: size),
        SizedBox(width: 145, child: modified),
      ],
      SizedBox(width: 100, child: actions),
    ],
  );
}

enum _FileRowAction { open, download, rename, delete }

class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.file,
    required this.compact,
    this.onOpen,
    this.onDownload,
    this.onRename,
    this.onDelete,
  });
  final DeviceFile file;
  final bool compact;
  final VoidCallback? onOpen, onDownload, onRename, onDelete;

  @override
  Widget build(BuildContext context) {
    final metadata = file.metadata;
    final type = file.directoryLink ? '目录链接' : metadata.type.label;
    final size = metadata.type == DeviceFileType.file
        ? _bytes(metadata.size)
        : '—';
    final date = _date(metadata.modified);
    final icon = switch (metadata.type) {
      DeviceFileType.directory => Icons.folder_rounded,
      DeviceFileType.link => Icons.link_rounded,
      DeviceFileType.file => Icons.insert_drive_file_outlined,
      DeviceFileType.special => Icons.description_outlined,
    };
    final callbacks = <_FileRowAction, VoidCallback>{
      _FileRowAction.open: ?onOpen,
      _FileRowAction.download: ?onDownload,
      _FileRowAction.rename: ?onRename,
      _FileRowAction.delete: ?onDelete,
    };
    return InkWell(
      onDoubleTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: _FileColumns(
          compact: compact,
          name: Row(
            children: [
              Icon(
                icon,
                size: 21,
                color: metadata.type == DeviceFileType.directory
                    ? Colors.amber.shade800
                    : Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Tooltip(
                      message: file.path,
                      child: Text(
                        file.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w500),
                      ),
                    ),
                    if (compact)
                      Text(
                        '$type · $size · $date',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
            ],
          ),
          type: Text(type),
          size: Text(size),
          modified: Text(date, style: Theme.of(context).textTheme.bodySmall),
          actions: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (onDownload != null)
                IconButton(
                  tooltip: '下载',
                  onPressed: onDownload,
                  iconSize: 20,
                  icon: const Icon(Icons.download_rounded),
                ),
              if (callbacks.isNotEmpty)
                PopupMenuButton<_FileRowAction>(
                  tooltip: '文件操作',
                  onSelected: (action) => callbacks[action]?.call(),
                  itemBuilder: (_) => [
                    if (onOpen != null)
                      const PopupMenuItem(
                        value: _FileRowAction.open,
                        child: Text('打开目录'),
                      ),
                    if (onDownload != null)
                      const PopupMenuItem(
                        value: _FileRowAction.download,
                        child: Text('下载'),
                      ),
                    if (onRename != null)
                      const PopupMenuItem(
                        value: _FileRowAction.rename,
                        child: Text('重命名'),
                      ),
                    if (onDelete != null)
                      const PopupMenuItem(
                        value: _FileRowAction.delete,
                        child: Text('删除'),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

String _bytes(int size) {
  if (size < 1024) return '$size B';
  if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(1)} KB';
  if (size < 1024 * 1024 * 1024) {
    return '${(size / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(size / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
}

String _date(DateTime value) {
  String two(int number) => number.toString().padLeft(2, '0');
  return '${value.year}-${two(value.month)}-${two(value.day)} ${two(value.hour)}:${two(value.minute)}';
}

class _FileTaskPanel extends StatelessWidget {
  const _FileTaskPanel({required this.tasks, required this.onCancel});
  final FileTaskSnapshot tasks;
  final ValueChanged<FileTask> onCancel;

  @override
  Widget build(BuildContext context) {
    final active = tasks.active;
    final colors = Theme.of(context).colorScheme;
    final items = [?active, ...tasks.queued, ...tasks.results];
    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border.all(color: Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(8),
      ),
      child: ExpansionTile(
        initiallyExpanded: active != null,
        visualDensity: VisualDensity.compact,
        title: Text(
          active == null
              ? '文件任务 · ${tasks.queued.length} 项等待 · ${tasks.results.length} 项记录'
              : '${active.task.action.label} · ${active.status.label} · ${tasks.queued.length} 项等待',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: active == null
            ? null
            : Padding(
                padding: const EdgeInsets.only(top: 5, bottom: 3),
                child: _TaskProgress(result: active),
              ),
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 160),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: items.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final result = items[index];
                final task = result.task;
                final isWaiting = result.status == FileTaskStatus.queued;
                final canCancel =
                    isWaiting ||
                    (task.action.isTransfer && result.status.canCancel);
                final path = task.action == FileAction.download
                    ? p.posix.basename(task.source)
                    : task.action == FileAction.upload
                    ? p.basename(task.source)
                    : p.posix.basename(task.target);
                return Padding(
                  padding: const EdgeInsets.fromLTRB(12, 7, 8, 7),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        switch (result.status) {
                          FileTaskStatus.succeeded =>
                            Icons.check_circle_outline,
                          FileTaskStatus.failed => Icons.error_outline,
                          FileTaskStatus.cancelled => Icons.cancel_outlined,
                          _ => Icons.schedule_rounded,
                        },
                        size: 18,
                        color: result.status == FileTaskStatus.failed
                            ? colors.error
                            : colors.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${task.action.label} · $path · ${result.status.label}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            SelectableText(
                              task.source == task.target
                                  ? task.target
                                  : '源：${task.source}\n目标：${task.target}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            if (result.message != null)
                              SelectableText(
                                result.message!,
                                style: TextStyle(
                                  color: result.status == FileTaskStatus.failed
                                      ? colors.error
                                      : colors.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (canCancel)
                        TextButton(
                          onPressed: () => onCancel(task),
                          child: const Text('取消'),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _TaskProgress extends StatelessWidget {
  const _TaskProgress({required this.result});
  final FileTaskResult result;

  @override
  Widget build(BuildContext context) {
    final total = result.task.sourceMetadata?.size ?? 0;
    final transferred = result.transferred;
    if (!result.task.action.isTransfer) {
      return const LinearProgressIndicator(minHeight: 3);
    }
    final progress = transferred != null && total > 0
        ? (transferred / total).clamp(0.0, 0.99).toDouble()
        : null;
    return Row(
      children: [
        Expanded(child: LinearProgressIndicator(minHeight: 3, value: progress)),
        if (progress != null) ...[
          const SizedBox(width: 9),
          Text(
            '${(progress * 100).floor()}% · ${_bytes(transferred!)} / ${_bytes(total)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}
