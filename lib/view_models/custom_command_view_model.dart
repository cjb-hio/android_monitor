import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/custom_command.dart';
import '../services/command_parser.dart';
import '../services/command_template_repository.dart';
import 'device_view_model.dart';

typedef CommandValidation = ({
  List<String>? arguments,
  int? timeout,
  String? error,
});

class CommandDraft {
  CommandDraft({
    required this.revision,
    this.templateId,
    this.name = '',
    this.description = '',
    this.command = '',
    this.timeoutText = '30',
    Iterable<CommandParameter> parameters = const [],
    Map<String, String> values = const {},
  }) : parameters = List.unmodifiable(parameters),
       values = Map.unmodifiable(values);

  final int revision;
  final String? templateId;
  final String name;
  final String description;
  final String command;
  final String timeoutText;
  final List<CommandParameter> parameters;
  final Map<String, String> values;

  factory CommandDraft.fromTemplate(
    CommandTemplate template,
    int revision, {
    bool duplicate = false,
  }) => CommandDraft(
    revision: revision,
    templateId: duplicate ? null : template.id,
    name: duplicate ? '${template.name}（副本）' : template.name,
    description: template.description,
    command: template.command,
    timeoutText: '${template.timeoutSeconds}',
    parameters: template.parameters,
  );

  String valueOf(CommandParameter parameter) =>
      values[parameter.name] ?? parameter.defaultValue;

  late final CommandValidation validation = _validate();

  CommandValidation _validate() {
    final timeout = int.tryParse(timeoutText);
    if (timeout == null ||
        timeout < 1 ||
        timeout > CommandTemplateRepository.maxTimeoutSeconds) {
      return (arguments: null, timeout: null, error: '超时时长须为 1–86400 秒。');
    }
    try {
      final parsed = CommandParser.parse(command);
      final arguments = parsed.resolve(parameters, values);
      return (arguments: arguments, timeout: timeout, error: null);
    } on FormatException catch (error) {
      return (arguments: null, timeout: timeout, error: error.message);
    }
  }

  CommandDraft copyWith({
    String? templateId,
    String? name,
    String? description,
    String? command,
    String? timeoutText,
    List<CommandParameter>? parameters,
    Map<String, String>? values,
  }) => CommandDraft(
    revision: revision,
    templateId: templateId ?? this.templateId,
    name: name ?? this.name,
    description: description ?? this.description,
    command: command ?? this.command,
    timeoutText: timeoutText ?? this.timeoutText,
    parameters: parameters ?? this.parameters,
    values: values ?? this.values,
  );
}

class CustomCommandState {
  const CustomCommandState({
    required this.templates,
    required this.tasks,
    required this.draft,
    this.query = '',
    this.selectedTaskId,
    this.saving = false,
  });

  final CommandTemplateSnapshot templates;
  final CommandTaskSnapshot tasks;
  final CommandDraft draft;
  final String query;
  final int? selectedTaskId;
  final bool saving;

  Iterable<CommandTemplate> get visibleTemplates => templates.templates.where(
    (template) =>
        template.name.toLowerCase().contains(query.trim().toLowerCase()),
  );
  CommandTaskResult? get selectedTask =>
      tasks.all
          .where((result) => result.task.id == selectedTaskId)
          .firstOrNull ??
      tasks.all.firstOrNull;

  CustomCommandState copyWith({
    CommandTemplateSnapshot? templates,
    CommandTaskSnapshot? tasks,
    CommandDraft? draft,
    String? query,
    int? selectedTaskId,
    bool? saving,
  }) => CustomCommandState(
    templates: templates ?? this.templates,
    tasks: tasks ?? this.tasks,
    draft: draft ?? this.draft,
    query: query ?? this.query,
    selectedTaskId: selectedTaskId ?? this.selectedTaskId,
    saving: saving ?? this.saving,
  );
}

final customCommandProvider = NotifierProvider.autoDispose
    .family<CustomCommandViewModel, CustomCommandState, String>(
      CustomCommandViewModel.new,
    );

class CustomCommandViewModel extends Notifier<CustomCommandState> {
  CustomCommandViewModel(this.serial);
  final String serial;

  @override
  CustomCommandState build() {
    final services = ref.watch(appServicesProvider);
    final repository = services.commandTemplates;
    final tasks = services.commandTasks;
    final templateSubscription = repository.updates.listen((snapshot) {
      state = state.copyWith(templates: snapshot);
    });
    final taskSubscription = tasks.updates.listen((changed) {
      if (changed == serial) {
        state = state.copyWith(tasks: tasks.snapshot(serial));
      }
    });
    ref.onDispose(() {
      unawaited(templateSubscription.cancel());
      unawaited(taskSubscription.cancel());
    });
    unawaited(
      Future<void>.microtask(() {
        if (ref.mounted) return repository.load();
      }),
    );
    return CustomCommandState(
      templates: repository.snapshot,
      tasks: tasks.snapshot(serial),
      draft: CommandDraft(revision: 0),
    );
  }

  void search(String query) => state = state.copyWith(query: query);
  Future<void> reloadTemplates() =>
      ref.read(appServicesProvider).commandTemplates.load();

  void newDraft() => state = state.copyWith(
    draft: CommandDraft(revision: state.draft.revision + 1),
  );
  void selectTemplate(CommandTemplate template) => state = state.copyWith(
    draft: CommandDraft.fromTemplate(template, state.draft.revision + 1),
  );
  void duplicateTemplate(CommandTemplate template) => state = state.copyWith(
    draft: CommandDraft.fromTemplate(
      template,
      state.draft.revision + 1,
      duplicate: true,
    ),
  );

  void setName(String value) =>
      state = state.copyWith(draft: state.draft.copyWith(name: value));
  void setDescription(String value) =>
      state = state.copyWith(draft: state.draft.copyWith(description: value));
  void setTimeout(String value) =>
      state = state.copyWith(draft: state.draft.copyWith(timeoutText: value));

  void setCommand(String command) {
    final draft = state.draft;
    final previous = {
      for (final parameter in draft.parameters) parameter.name: parameter,
    };
    final names = CommandParser.parameterNames(command);
    final parameters = [
      for (final name in names)
        previous[name] ?? CommandParameter(name: name, label: name),
    ];
    final values = {
      for (final name in names)
        if (draft.values.containsKey(name)) name: draft.values[name]!,
    };
    state = state.copyWith(
      draft: draft.copyWith(
        command: command,
        parameters: parameters,
        values: values,
      ),
    );
  }

  void setParameterValue(String name, String value) => state = state.copyWith(
    draft: state.draft.copyWith(values: {...state.draft.values, name: value}),
  );
  void configureParameter(CommandParameter updated) => state = state.copyWith(
    draft: state.draft.copyWith(
      parameters: [
        for (final parameter in state.draft.parameters)
          parameter.name == updated.name ? updated : parameter,
      ],
    ),
  );

  Future<void> save() async {
    if (state.saving) return;
    final draft = state.draft;
    final timeout = int.tryParse(draft.timeoutText);
    if (timeout == null) throw const FormatException('请输入有效的超时时长。');
    final repository = ref.read(appServicesProvider).commandTemplates;
    state = state.copyWith(saving: true);
    try {
      final saved = await repository.save(
        id: draft.templateId,
        name: draft.name,
        description: draft.description,
        command: draft.command,
        parameters: draft.parameters,
        timeoutSeconds: timeout,
      );
      if (ref.mounted && identical(state.draft, draft)) {
        state = state.copyWith(
          draft: CommandDraft.fromTemplate(
            saved,
            draft.revision + 1,
          ).copyWith(values: draft.values),
        );
      }
    } finally {
      if (ref.mounted) state = state.copyWith(saving: false);
    }
  }

  Future<void> deleteTemplate(CommandTemplate template) async {
    await ref.read(appServicesProvider).commandTemplates.delete(template.id);
    if (ref.mounted && state.draft.templateId == template.id) newDraft();
  }

  void execute() {
    final draft = state.draft;
    final validation = draft.validation;
    if (validation.error != null) throw FormatException(validation.error!);
    final manager = ref.read(appServicesProvider).commandTasks;
    final task = manager.enqueue(
      serial: serial,
      name: draft.name,
      command: draft.command,
      parameters: draft.parameters,
      values: draft.values,
      timeoutSeconds: validation.timeout!,
    );
    state = state.copyWith(
      tasks: manager.snapshot(serial),
      selectedTaskId: task.id,
    );
  }

  void selectTask(int id) => state = state.copyWith(selectedTaskId: id);
  void cancel(int id) =>
      ref.read(appServicesProvider).commandTasks.cancel(serial, id);

  static Future<void> exportResult(CommandTaskResult result, String path) =>
      File(path).writeAsString(result.exportText);
}
