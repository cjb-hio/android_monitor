import 'dart:async';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/custom_command.dart';
import '../models/device.dart';
import '../services/command_parser.dart';
import '../view_models/custom_command_view_model.dart';

const _templateFileTypes = [
  XTypeGroup(label: 'JSON 模板文件', extensions: ['json']),
];

class CustomCommandPage extends ConsumerStatefulWidget {
  const CustomCommandPage({super.key, this.device});

  final AndroidDevice? device;

  @override
  ConsumerState<CustomCommandPage> createState() => _CustomCommandPageState();
}

class _CustomCommandPageState extends ConsumerState<CustomCommandPage>
    with AutomaticKeepAliveClientMixin {
  final _outputScroll = ScrollController();
  bool _followOutput = true;
  bool _followScheduled = false;
  bool _templatesCollapsed = false;
  double _editorRatio = 0.62;

  @override
  bool get wantKeepAlive => true;

  CustomCommandViewModel get _viewModel =>
      ref.read(customCommandProvider(widget.device?.serial).notifier);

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

  Future<void> _newTemplate() =>
      _showTemplateDialog(CommandDraft(revision: 0), create: true);

  Future<void> _duplicateTemplate(CommandTemplate template) =>
      _showTemplateDialog(
        CommandDraft.fromTemplate(template, 0, duplicate: true),
        create: true,
      );

  Future<void> _save() => _showTemplateDialog(
    ref.read(customCommandProvider(widget.device?.serial)).draft,
    create: false,
  );

  Future<void> _showTemplateDialog(
    CommandDraft initialDraft, {
    required bool create,
  }) async {
    var draft = initialDraft;
    var saving = false;
    String? error;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          void update(CommandDraft value) => setDialogState(() {
            draft = value;
            error = null;
          });

          Future<void> submit() async {
            setDialogState(() {
              saving = true;
              error = null;
            });
            try {
              if (!mounted) throw StateError('命令工作区已关闭。');
              await _viewModel.saveDraft(draft);
              if (context.mounted) Navigator.pop(context, true);
            } catch (failure) {
              if (context.mounted) {
                setDialogState(() {
                  saving = false;
                  error = failure is FormatException
                      ? failure.message
                      : '$failure';
                });
              }
            }
          }

          return PopScope(
            canPop: !saving,
            child: AlertDialog(
              title: Text(
                create
                    ? '新建命令模板'
                    : initialDraft.templateId == null
                    ? '保存命令模板'
                    : '保存模板修改',
              ),
              scrollable: true,
              content: SizedBox(
                width: create ? 520 : 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            initialValue: draft.name,
                            autofocus: true,
                            enabled: !saving,
                            onChanged: (value) =>
                                update(draft.copyWith(name: value)),
                            decoration: const InputDecoration(
                              labelText: '模板名称',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        if (create) ...[
                          const SizedBox(width: 12),
                          SizedBox(
                            width: 112,
                            child: TextFormField(
                              initialValue: draft.timeoutText,
                              enabled: !saving,
                              onChanged: (value) =>
                                  update(draft.copyWith(timeoutText: value)),
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: const InputDecoration(
                                labelText: '超时（秒）',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (create) ...[
                      const SizedBox(height: 12),
                      TextFormField(
                        initialValue: draft.command,
                        enabled: !saving,
                        onChanged: (value) =>
                            update(draft.copyWith(command: value)),
                        minLines: 4,
                        maxLines: 6,
                        style: const TextStyle(fontFamily: 'monospace'),
                        decoration: const InputDecoration(
                          labelText: 'ADB 命令',
                          hintText: 'adb devices -l',
                          alignLabelWithHint: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    TextFormField(
                      initialValue: draft.description,
                      enabled: !saving,
                      onChanged: (value) =>
                          update(draft.copyWith(description: value)),
                      minLines: 2,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        labelText: '说明（可选）',
                        alignLabelWithHint: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed:
                      saving ||
                          draft.name.trim().isEmpty ||
                          draft.command.trim().isEmpty
                      ? null
                      : submit,
                  child: Text(saving ? '保存中…' : '保存'),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (saved == true) _notice('命令模板已保存。');
  }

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

  Future<void> _importTemplates() => _run(() async {
    final file = await openFile(acceptedTypeGroups: _templateFileTypes);
    if (file == null || !mounted) return;
    final result = await _viewModel.importTemplates(file.path);
    final summary = [
      '已导入 ${result.added} 个模板',
      if (result.skipped > 0) '跳过 ${result.skipped} 个重复模板',
      if (result.conflicts > 0) '${result.conflicts} 个冲突模板已另存',
    ].join('，');
    _notice('$summary。');
  });

  Future<void> _exportTemplates([CommandTemplate? template]) => _run(() async {
    final location = await getSaveLocation(
      suggestedName: template == null
          ? 'adb-command-templates.json'
          : 'adb-template-${template.id.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_')}.json',
      acceptedTypeGroups: _templateFileTypes,
    );
    if (location == null || !mounted) return;
    await _viewModel.exportTemplates(location.path, template: template);
    _notice(template == null ? '全部命令模板已导出。' : '命令模板已导出。');
  });

  Future<void> _copy(CommandTaskResult result) => _run(() async {
    await Clipboard.setData(ClipboardData(text: result.outputText));
    _notice('已复制命令输出。');
  });

  Future<void> _sendInput(CommandTaskResult result) async {
    var input = '';
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('发送命令输入'),
        content: SizedBox(
          width: 400,
          child: TextField(
            autofocus: true,
            onChanged: (value) => input = value,
            onSubmitted: (value) => Navigator.pop(context, value),
            decoration: const InputDecoration(
              labelText: '输入内容',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, input),
            child: const Text('发送'),
          ),
        ],
      ),
    );
    if (text != null && mounted) {
      await _run(() => _viewModel.sendInput(result.task.id, text));
    }
  }

  Future<void> _export(CommandTaskResult result) => _run(() async {
    final serial = (result.task.serial ?? 'global').replaceAll(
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
    super.build(context);
    final provider = customCommandProvider(widget.device?.serial);
    final state = ref.watch(provider);
    final viewModel = ref.read(provider.notifier);
    ref.listen(
      provider.select((value) => value.selectedTask),
      (_, _) => _follow(),
    );
    final templatePanel = _TemplatePanel(
      state: state,
      collapsed: _templatesCollapsed,
      onToggle: () =>
          setState(() => _templatesCollapsed = !_templatesCollapsed),
      onNew: _newTemplate,
      onSearch: viewModel.search,
      onSelect: viewModel.selectTemplate,
      onDuplicate: _duplicateTemplate,
      onDelete: _delete,
      onImport: _importTemplates,
      onExportAll: _exportTemplates,
      onExport: _exportTemplates,
      onReload: viewModel.reloadTemplates,
    );
    final workspace = LayoutBuilder(
      builder: (context, constraints) {
        const dividerHeight = 12.0;
        final height = math.max(0.0, constraints.maxHeight - dividerHeight);
        final minEditorHeight = math.min(180.0, height * 0.52);
        final maxEditorHeight = height - math.min(130.0, height * 0.28);
        final editorHeight = (height * _editorRatio).clamp(
          minEditorHeight,
          maxEditorHeight,
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: editorHeight,
              child: _CommandEditor(
                state: state,
                device: widget.device,
                viewModel: viewModel,
                onSave: _save,
                onExecute: () => _run(viewModel.execute),
              ),
            ),
            MouseRegion(
              cursor: SystemMouseCursors.resizeUpDown,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragStart: (_) {
                  if (height > 0) _editorRatio = editorHeight / height;
                },
                onVerticalDragUpdate: (details) {
                  if (height <= 0) return;
                  setState(() {
                    _editorRatio =
                        ((_editorRatio * height + details.delta.dy).clamp(
                          minEditorHeight,
                          maxEditorHeight,
                        )) /
                        height;
                  });
                },
                child: SizedBox(
                  height: dividerHeight,
                  child: Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.outlineVariant,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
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
                onInput: _sendInput,
                onCloseInput: (id) => _run(() => viewModel.sendInput(id, null)),
                onCopy: _copy,
                onExport: _export,
              ),
            ),
          ],
        );
      },
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: LayoutBuilder(
        builder: (context, constraints) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: _templatesCollapsed
                    ? 48
                    : (constraints.maxWidth * 0.36).clamp(150.0, 210.0),
                child: templatePanel,
              ),
              const SizedBox(width: 12),
              Expanded(child: workspace),
            ],
          );
        },
      ),
    );
  }
}

enum _TemplateAction { edit, duplicate, export, delete }

class _TemplatePanel extends StatelessWidget {
  const _TemplatePanel({
    required this.state,
    required this.collapsed,
    required this.onToggle,
    required this.onNew,
    required this.onSearch,
    required this.onSelect,
    required this.onDuplicate,
    required this.onDelete,
    required this.onImport,
    required this.onExportAll,
    required this.onExport,
    required this.onReload,
  });
  final CustomCommandState state;
  final bool collapsed;
  final VoidCallback onToggle;
  final VoidCallback onNew, onImport, onExportAll;
  final ValueChanged<String> onSearch;
  final ValueChanged<CommandTemplate> onSelect, onDuplicate, onDelete, onExport;
  final VoidCallback onReload;

  @override
  Widget build(BuildContext context) {
    final canImport = !state.saving;
    final canExport = !state.saving && state.templates.loaded;
    if (collapsed) {
      return _Panel(
        child: Column(
          children: [
            IconButton(
              tooltip: '展开命令模板',
              onPressed: onToggle,
              icon: const Icon(Icons.keyboard_double_arrow_right_rounded),
            ),
            IconButton(
              tooltip: '新建命令模板',
              onPressed: state.saving ? null : onNew,
              icon: const Icon(Icons.add_rounded),
            ),
            IconButton(
              tooltip: '导入命令模板',
              onPressed: canImport ? onImport : null,
              icon: const Icon(Icons.file_open_outlined),
            ),
            IconButton(
              tooltip: '导出全部模板',
              onPressed: canExport ? onExportAll : null,
              icon: const Icon(Icons.save_alt_rounded),
            ),
          ],
        ),
      );
    }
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
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  tooltip: '新建命令模板',
                  onPressed: state.saving ? null : onNew,
                  icon: const Icon(Icons.add_rounded),
                ),
                IconButton(
                  tooltip: '折叠命令模板',
                  onPressed: onToggle,
                  icon: const Icon(Icons.keyboard_double_arrow_left_rounded),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
            child: TextFormField(
              key: ValueKey('template-search-${state.draft.revision}'),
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
                              case _TemplateAction.export:
                                onExport(template);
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
                              value: _TemplateAction.export,
                              child: Text('导出模板'),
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
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              children: [
                Expanded(
                  child: Tooltip(
                    message: '导入命令模板',
                    child: TextButton.icon(
                      onPressed: canImport ? onImport : null,
                      icon: const Icon(Icons.file_open_outlined, size: 17),
                      label: const Text('导入'),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Tooltip(
                    message: '导出全部模板',
                    child: TextButton.icon(
                      onPressed: canExport ? onExportAll : null,
                      icon: const Icon(Icons.save_alt_rounded, size: 17),
                      label: const Text('导出'),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                      ),
                    ),
                  ),
                ),
              ],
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
    required this.viewModel,
    required this.onSave,
    required this.onExecute,
  });
  final CustomCommandState state;
  final AndroidDevice? device;
  final CustomCommandViewModel viewModel;
  final VoidCallback onSave, onExecute;

  @override
  Widget build(BuildContext context) {
    final draft = state.draft;
    final validation = draft.validation;
    final colors = Theme.of(context).colorScheme;
    final parsed = validation.command;
    final preview = parsed == null
        ? null
        : CommandParser.preview(parsed.arguments);
    final target = parsed == null
        ? null
        : parsed.target == null && device != null
        ? '默认设备 ${device!.name} (${device!.serial})'
        : parsed.targetFor(device?.serial);
    final small = Theme.of(context).textTheme.bodySmall;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final saveLabel = draft.templateId == null ? '保存模板' : '保存修改';
                final title = draft.name.isEmpty ? '临时命令' : draft.name;
                return Row(
                  children: [
                    Expanded(
                      child: Tooltip(
                        message: title,
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '新建临时命令',
                      onPressed: state.saving ? null : viewModel.newDraft,
                      icon: const Icon(Icons.note_add_outlined, size: 19),
                    ),
                    const SizedBox(width: 4),
                    SizedBox(
                      width: 90,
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
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 8,
                          ),
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (constraints.maxWidth < 340)
                      IconButton(
                        tooltip: saveLabel,
                        onPressed: state.saving ? null : onSave,
                        icon: const Icon(Icons.save_outlined, size: 19),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: state.saving ? null : onSave,
                        icon: const Icon(Icons.save_outlined, size: 18),
                        label: Text(saveLabel),
                      ),
                  ],
                );
              },
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final commandHeight = math.max(
                  84.0,
                  constraints.maxHeight - 64,
                );
                return SingleChildScrollView(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: commandHeight,
                        child: TextFormField(
                          key: ValueKey('command-${draft.revision}'),
                          initialValue: draft.command,
                          onChanged: viewModel.setCommand,
                          expands: true,
                          minLines: null,
                          maxLines: null,
                          textAlignVertical: TextAlignVertical.top,
                          style: const TextStyle(fontFamily: 'monospace'),
                          decoration: const InputDecoration(
                            labelText: 'ADB 命令',
                            hintText: 'adb devices -l',
                            alignLabelWithHint: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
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
                                    ? '输入命令后展示完整命令。'
                                    : validation.error ?? '请输入有效的 ADB 命令。',
                                style: TextStyle(
                                  color: draft.command.trim().isEmpty
                                      ? colors.onSurfaceVariant
                                      : colors.error,
                                  fontSize: 12,
                                ),
                              ),
                      ),
                      const SizedBox(height: 6),
                      if (target != null) Text('设备选择：$target', style: small),
                      Text('本机相对路径默认以用户主目录为基准。', style: small),
                    ],
                  ),
                );
              },
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 8, 2),
            child: Row(
              children: [
                Expanded(
                  child: Tooltip(
                    message: validation.error ?? '将使用内置 ADB 执行',
                    child: Text(
                      validation.error ?? '将使用内置 ADB 执行',
                      style: small?.copyWith(
                        color:
                            draft.command.trim().isNotEmpty &&
                                validation.error != null
                            ? colors.error
                            : colors.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                FilledButton.icon(
                  onPressed: preview != null ? onExecute : null,
                  icon: const Icon(Icons.play_arrow_rounded, size: 20),
                  label: const Text('执行'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

enum _RunningCommandAction { input, closeInput, cancel }

class _CommandOutputPanel extends StatelessWidget {
  const _CommandOutputPanel({
    required this.state,
    required this.scroll,
    required this.followOutput,
    required this.onFollow,
    required this.onSelect,
    required this.onCancel,
    required this.onInput,
    required this.onCloseInput,
    required this.onCopy,
    required this.onExport,
  });
  final CustomCommandState state;
  final ScrollController scroll;
  final bool followOutput;
  final VoidCallback onFollow;
  final ValueChanged<int> onSelect, onCancel;
  final ValueChanged<int> onCloseInput;
  final ValueChanged<CommandTaskResult> onInput;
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
            padding: const EdgeInsets.fromLTRB(12, 2, 5, 2),
            child: Row(
              children: [
                Expanded(
                  child: result == null
                      ? const Text(
                          '命令任务与输出',
                          style: TextStyle(fontWeight: FontWeight.w700),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        )
                      : DropdownButton<int>(
                          value: result.task.id,
                          isExpanded: true,
                          isDense: true,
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
                if (result != null && result.acceptsInput)
                  PopupMenuButton<_RunningCommandAction>(
                    tooltip: '命令输入与取消',
                    icon: const Icon(Icons.keyboard_alt_outlined, size: 20),
                    onSelected: (action) {
                      switch (action) {
                        case _RunningCommandAction.input:
                          onInput(result);
                        case _RunningCommandAction.closeInput:
                          onCloseInput(result.task.id);
                        case _RunningCommandAction.cancel:
                          onCancel(result.task.id);
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: _RunningCommandAction.input,
                        child: Text('发送输入'),
                      ),
                      PopupMenuItem(
                        value: _RunningCommandAction.closeInput,
                        child: Text('关闭输入（EOF）'),
                      ),
                      PopupMenuItem(
                        value: _RunningCommandAction.cancel,
                        child: Text('取消任务'),
                      ),
                    ],
                  )
                else if (result != null && result.status.canCancel)
                  IconButton(
                    tooltip: '取消任务',
                    onPressed: () => onCancel(result.task.id),
                    icon: const Icon(Icons.stop_circle_outlined, size: 20),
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
          else
            Expanded(
              child: CustomScrollView(
                controller: scroll,
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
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
                          Text('设备选择：${result.task.target}', style: small),
                          Wrap(
                            spacing: 12,
                            runSpacing: 3,
                            children: [
                              Text(
                                result.status.label,
                                style: small?.copyWith(
                                  color:
                                      result.status ==
                                              CommandTaskStatus.failed ||
                                          result.status ==
                                              CommandTaskStatus.timedOut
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
                                Text(
                                  '${state.tasks.queued.length} 项等待',
                                  style: small,
                                ),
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
                  ),
                  SliverToBoxAdapter(
                    child:
                        result.status == CommandTaskStatus.running ||
                            result.status == CommandTaskStatus.stopping
                        ? const LinearProgressIndicator(minHeight: 2)
                        : const Divider(height: 1),
                  ),
                  if (result.output.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Text(
                          result.status == CommandTaskStatus.queued
                              ? '命令等待执行'
                              : '暂无输出',
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      sliver: SliverList.builder(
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
              ),
            ),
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
