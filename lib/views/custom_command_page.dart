import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/custom_command.dart';
import '../models/device.dart';
import '../services/command_parser.dart';
import '../view_models/custom_command_view_model.dart';

class CustomCommandPage extends ConsumerStatefulWidget {
  const CustomCommandPage({
    super.key,
    required this.device,
    required this.available,
  });

  final AndroidDevice device;
  final bool available;

  @override
  ConsumerState<CustomCommandPage> createState() => _CustomCommandPageState();
}

class _CustomCommandPageState extends ConsumerState<CustomCommandPage> {
  final _outputScroll = ScrollController();
  bool _followOutput = true;
  bool _followScheduled = false;

  CustomCommandViewModel get _viewModel =>
      ref.read(customCommandProvider(widget.device.serial).notifier);

  @override
  void dispose() {
    _outputScroll.dispose();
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
      _notice(error is FormatException ? error.message : '$error');
    }
  }

  void _follow() {
    if (_followScheduled || !_followOutput) return;
    _followScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _followScheduled = false;
      if (mounted && _followOutput && _outputScroll.hasClients) {
        _outputScroll.jumpTo(_outputScroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _save() => _run(() async {
    await _viewModel.save();
    _notice('命令模板已保存。');
  });

  Future<void> _delete(CommandTemplate template) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除命令模板？'),
        content: Text('删除「${template.name}」？已有命令任务及结果仍会保留。'),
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
    if (confirmed == true && mounted) {
      await _run(() => _viewModel.deleteTemplate(template));
    }
  }

  Future<void> _configureParameter(CommandParameter parameter) async {
    var label = parameter.label;
    var defaultValue = parameter.defaultValue;
    var required = parameter.isRequired;
    final updated = await showDialog<CommandParameter>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('参数配置 · ${parameter.name}'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: label,
                  onChanged: (value) => setDialogState(() => label = value),
                  decoration: const InputDecoration(
                    labelText: '显示名称',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  initialValue: defaultValue,
                  onChanged: (value) => defaultValue = value,
                  decoration: const InputDecoration(
                    labelText: '默认值',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 6),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: required,
                  onChanged: (value) =>
                      setDialogState(() => required = value ?? true),
                  title: const Text('必填参数'),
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
              onPressed: label.trim().isEmpty
                  ? null
                  : () => Navigator.pop(
                      context,
                      CommandParameter(
                        name: parameter.name,
                        label: label.trim(),
                        defaultValue: defaultValue,
                        isRequired: required,
                      ),
                    ),
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    );
    if (updated != null && mounted) _viewModel.configureParameter(updated);
  }

  Future<void> _copy(CommandTaskResult result) => _run(() async {
    await Clipboard.setData(ClipboardData(text: result.outputText));
    _notice('已复制命令输出。');
  });

  Future<void> _export(CommandTaskResult result) => _run(() async {
    final serial = result.task.serial.replaceAll(
      RegExp(r'[^a-zA-Z0-9._-]'),
      '_',
    );
    final location = await getSaveLocation(
      suggestedName: 'command-$serial-${result.task.id}.txt',
      acceptedTypeGroups: const [
        XTypeGroup(label: '文本文件', extensions: ['txt']),
      ],
    );
    if (location == null) return;
    await CustomCommandViewModel.exportResult(result, location.path);
    _notice('命令结果已导出。');
  });

  @override
  Widget build(BuildContext context) {
    final provider = customCommandProvider(widget.device.serial);
    final state = ref.watch(provider);
    final viewModel = ref.read(provider.notifier);
    ref.listen(
      provider.select((value) => value.selectedTask),
      (_, _) => _follow(),
    );
    final connected =
        widget.available && widget.device.status == ConnectionStatus.connected;
    final templatePanel = _TemplatePanel(
      state: state,
      onNew: viewModel.newDraft,
      onSearch: viewModel.search,
      onSelect: viewModel.selectTemplate,
      onDuplicate: viewModel.duplicateTemplate,
      onDelete: _delete,
      onReload: viewModel.reloadTemplates,
    );
    final workspace = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 5,
          child: _CommandEditor(
            state: state,
            device: widget.device,
            connected: connected,
            viewModel: viewModel,
            onSave: _save,
            onExecute: () => _run(viewModel.execute),
            onConfigure: _configureParameter,
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          flex: 5,
          child: _CommandOutputPanel(
            state: state,
            scroll: _outputScroll,
            followOutput: _followOutput,
            onFollow: () {
              setState(() => _followOutput = !_followOutput);
              _follow();
            },
            onSelect: viewModel.selectTask,
            onCancel: viewModel.cancel,
            onCopy: _copy,
            onExport: _export,
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 660) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(height: 170, child: templatePanel),
                const SizedBox(height: 10),
                Expanded(child: workspace),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: 210, child: templatePanel),
              const SizedBox(width: 12),
              Expanded(child: workspace),
            ],
          );
        },
      ),
    );
  }
}

enum _TemplateAction { edit, duplicate, delete }

class _TemplatePanel extends StatelessWidget {
  const _TemplatePanel({
    required this.state,
    required this.onNew,
    required this.onSearch,
    required this.onSelect,
    required this.onDuplicate,
    required this.onDelete,
    required this.onReload,
  });
  final CustomCommandState state;
  final VoidCallback onNew;
  final ValueChanged<String> onSearch;
  final ValueChanged<CommandTemplate> onSelect, onDuplicate, onDelete;
  final VoidCallback onReload;

  @override
  Widget build(BuildContext context) {
    final templates = state.visibleTemplates.toList();
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 5, 4),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    '命令模板',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  tooltip: '新建命令',
                  onPressed: state.saving ? null : onNew,
                  icon: const Icon(Icons.add_rounded),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
            child: TextFormField(
              initialValue: state.query,
              onChanged: onSearch,
              decoration: const InputDecoration(
                isDense: true,
                hintText: '搜索模板名称',
                prefixIcon: Icon(Icons.search, size: 18),
                border: OutlineInputBorder(),
              ),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: state.templates.loading
                ? const Center(child: CircularProgressIndicator())
                : state.templates.error != null
                ? Padding(
                    padding: const EdgeInsets.all(9),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: SingleChildScrollView(
                            child: Text(
                              state.templates.error!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: onReload,
                          child: const Text('重新加载'),
                        ),
                      ],
                    ),
                  )
                : templates.isEmpty
                ? const Center(child: Text('暂无符合条件的模板'))
                : ListView.builder(
                    padding: const EdgeInsets.all(5),
                    itemCount: templates.length,
                    itemBuilder: (context, index) {
                      final template = templates[index];
                      final selected = template.id == state.draft.templateId;
                      return ListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.only(
                          left: 8,
                          right: 0,
                        ),
                        selected: selected,
                        selectedTileColor: Theme.of(
                          context,
                        ).colorScheme.primary.withValues(alpha: 0.09),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(7),
                        ),
                        title: Text(
                          template.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          template.command,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: state.saving ? null : () => onSelect(template),
                        trailing: PopupMenuButton<_TemplateAction>(
                          enabled: !state.saving,
                          tooltip: '模板操作',
                          onSelected: (action) {
                            switch (action) {
                              case _TemplateAction.edit:
                                onSelect(template);
                              case _TemplateAction.duplicate:
                                onDuplicate(template);
                              case _TemplateAction.delete:
                                onDelete(template);
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: _TemplateAction.edit,
                              child: Text('编辑'),
                            ),
                            PopupMenuItem(
                              value: _TemplateAction.duplicate,
                              child: Text('复制为新模板'),
                            ),
                            PopupMenuItem(
                              value: _TemplateAction.delete,
                              child: Text('删除'),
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

class _CommandEditor extends StatelessWidget {
  const _CommandEditor({
    required this.state,
    required this.device,
    required this.connected,
    required this.viewModel,
    required this.onSave,
    required this.onExecute,
    required this.onConfigure,
  });
  final CustomCommandState state;
  final AndroidDevice device;
  final bool connected;
  final CustomCommandViewModel viewModel;
  final VoidCallback onSave, onExecute;
  final ValueChanged<CommandParameter> onConfigure;

  @override
  Widget build(BuildContext context) {
    final draft = state.draft;
    final validation = draft.validation;
    final colors = Theme.of(context).colorScheme;
    final preview = validation.arguments == null
        ? null
        : CommandParser.preview(device.serial, validation.arguments!);
    final small = Theme.of(context).textTheme.bodySmall;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    draft.templateId == null ? '临时命令 / 新模板' : '编辑命令模板',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: state.saving ? null : onSave,
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: Text(draft.templateId == null ? '保存模板' : '保存修改'),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          key: ValueKey('name-${draft.revision}'),
                          initialValue: draft.name,
                          onChanged: viewModel.setName,
                          decoration: const InputDecoration(
                            labelText: '模板名称',
                            hintText: '临时执行可留空',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 118,
                        child: TextFormField(
                          key: ValueKey('timeout-${draft.revision}'),
                          initialValue: draft.timeoutText,
                          onChanged: viewModel.setTimeout,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          decoration: const InputDecoration(
                            labelText: '超时（秒）',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    key: ValueKey('description-${draft.revision}'),
                    initialValue: draft.description,
                    onChanged: viewModel.setDescription,
                    decoration: const InputDecoration(
                      labelText: '说明（可选）',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    key: ValueKey('command-${draft.revision}'),
                    initialValue: draft.command,
                    onChanged: viewModel.setCommand,
                    minLines: 2,
                    maxLines: 5,
                    style: const TextStyle(fontFamily: 'monospace'),
                    decoration: const InputDecoration(
                      labelText: 'ADB 命令',
                      hintText: 'adb shell dumpsys package {{package}}',
                      alignLabelWithHint: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '使用 {{参数名}} 定义参数，当前设备由应用自动指定。本机相对路径默认以用户主目录为基准。',
                    style: small,
                  ),
                  if (draft.parameters.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Text(
                      '运行时参数',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    for (final parameter in draft.parameters)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                key: ValueKey((
                                  draft.revision,
                                  parameter.name,
                                  parameter.defaultValue,
                                  parameter.label,
                                )),
                                initialValue: draft.valueOf(parameter),
                                onChanged: (value) => viewModel
                                    .setParameterValue(parameter.name, value),
                                decoration: InputDecoration(
                                  labelText:
                                      '${parameter.label}${parameter.isRequired ? ' *' : ''}',
                                  helperText: '{{${parameter.name}}}',
                                  isDense: true,
                                  border: const OutlineInputBorder(),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: '配置参数 ${parameter.name}',
                              onPressed: () => onConfigure(parameter),
                              icon: const Icon(
                                Icons.settings_outlined,
                                size: 19,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                  const SizedBox(height: 8),
                  Text('目标设备：${device.name} (${device.serial})', style: small),
                  const SizedBox(height: 5),
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: preview != null
                        ? SelectableText(
                            preview,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12,
                            ),
                          )
                        : Text(
                            draft.command.trim().isEmpty
                                ? '填写命令和参数后展示完整命令。'
                                : validation.error ?? '请填写命令参数。',
                            style: TextStyle(
                              color: draft.command.trim().isEmpty
                                  ? colors.onSurfaceVariant
                                  : colors.error,
                              fontSize: 12,
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 10, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    connected ? '将使用内置 ADB 执行' : '设备当前不可用',
                    style: small,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                FilledButton.icon(
                  onPressed: connected && preview != null ? onExecute : null,
                  icon: const Icon(Icons.play_arrow_rounded, size: 20),
                  label: const Text('执行'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CommandOutputPanel extends StatelessWidget {
  const _CommandOutputPanel({
    required this.state,
    required this.scroll,
    required this.followOutput,
    required this.onFollow,
    required this.onSelect,
    required this.onCancel,
    required this.onCopy,
    required this.onExport,
  });
  final CustomCommandState state;
  final ScrollController scroll;
  final bool followOutput;
  final VoidCallback onFollow;
  final ValueChanged<int> onSelect, onCancel;
  final ValueChanged<CommandTaskResult> onCopy, onExport;

  @override
  Widget build(BuildContext context) {
    final result = state.selectedTask;
    final tasks = state.tasks.all.toList();
    final colors = Theme.of(context).colorScheme;
    final small = Theme.of(context).textTheme.bodySmall;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 5, 5, 4),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    '命令任务与输出',
                    style: TextStyle(fontWeight: FontWeight.w700),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  tooltip: followOutput ? '自动滚动：开启' : '自动滚动：关闭',
                  onPressed: onFollow,
                  icon: Icon(
                    followOutput
                        ? Icons.vertical_align_bottom
                        : Icons.pause_rounded,
                    size: 20,
                    color: followOutput ? colors.primary : null,
                  ),
                ),
                IconButton(
                  tooltip: '复制输出',
                  onPressed: result == null || result.output.isEmpty
                      ? null
                      : () => onCopy(result),
                  icon: const Icon(Icons.copy_outlined, size: 19),
                ),
                IconButton(
                  tooltip: '导出结果',
                  onPressed: result == null ? null : () => onExport(result),
                  icon: const Icon(Icons.save_alt_rounded, size: 20),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (result == null)
            const Expanded(child: Center(child: Text('执行命令后在这里查看输出和任务结果。')))
          else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 3, 10, 0),
              child: Row(
                children: [
                  Expanded(
                    child: DropdownButton<int>(
                      value: result.task.id,
                      isExpanded: true,
                      underline: const SizedBox.shrink(),
                      items: [
                        for (final item in tasks)
                          DropdownMenuItem(
                            value: item.task.id,
                            child: Text(
                              '#${item.task.id} ${item.task.name} · ${item.status.label}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (id) {
                        if (id != null) onSelect(id);
                      },
                    ),
                  ),
                  if (result.status.canCancel)
                    TextButton(
                      onPressed: () => onCancel(result.task.id),
                      child: const Text('取消'),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Tooltip(
                    message: result.task.command,
                    child: Text(
                      result.task.command,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 12,
                    runSpacing: 3,
                    children: [
                      Text(
                        result.status.label,
                        style: small?.copyWith(
                          color:
                              result.status == CommandTaskStatus.failed ||
                                  result.status == CommandTaskStatus.timedOut
                              ? colors.error
                              : colors.primary,
                        ),
                      ),
                      Text(
                        '耗时 ${(result.elapsed.inMilliseconds / 1000).toStringAsFixed(1)} s',
                        style: small,
                      ),
                      if (result.exitCode != null)
                        Text('退出码 ${result.exitCode}', style: small),
                      if (state.tasks.queued.isNotEmpty)
                        Text('${state.tasks.queued.length} 项等待', style: small),
                    ],
                  ),
                  if (result.message != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Tooltip(
                        message: result.message!,
                        child: Text(
                          result.message!,
                          style: small?.copyWith(color: colors.error),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  if (result.truncated)
                    Text(
                      '较早的输出已截断，仅保留最近的文本。',
                      style: small?.copyWith(color: colors.error),
                    ),
                ],
              ),
            ),
            if (result.status == CommandTaskStatus.running ||
                result.status == CommandTaskStatus.stopping)
              const LinearProgressIndicator(minHeight: 2)
            else
              const Divider(height: 1),
            Expanded(
              child: result.output.isEmpty
                  ? Center(
                      child: Text(
                        result.status == CommandTaskStatus.queued
                            ? '命令等待执行'
                            : '暂无输出',
                      ),
                    )
                  : ListView.builder(
                      controller: scroll,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      itemCount: result.output.length,
                      itemBuilder: (context, index) {
                        final chunk = result.output[index];
                        final isError =
                            chunk.source == CommandOutputSource.stderr;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 54,
                                child: Text(
                                  chunk.source.name,
                                  style: small?.copyWith(
                                    fontSize: 11,
                                    color: isError
                                        ? colors.error
                                        : colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: SelectableText(
                                  chunk.text,
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 12,
                                    color: isError
                                        ? colors.error
                                        : colors.onSurface,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: Theme.of(context).dividerColor),
    ),
    child: child,
  );
}
