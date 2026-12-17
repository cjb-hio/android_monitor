import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/device.dart';
import '../models/device_file.dart';
import '../services/file_repository.dart';
import 'device_view_model.dart';

enum FileSort {
  name('名称'),
  size('大小'),
  modified('修改时间');

  const FileSort(this.label);
  final String label;
}

class FileManagementState {
  FileManagementState({
    required this.directory,
    required this.tasks,
    this.query = '',
    this.sort = FileSort.name,
    this.ascending = true,
    List<DeviceFile>? visibleEntries,
  }) : visibleEntries =
           visibleEntries ?? _visible(directory, query, sort, ascending);

  final FileDirectorySnapshot directory;
  final FileTaskSnapshot tasks;
  final String query;
  final FileSort sort;
  final bool ascending;
  final List<DeviceFile> visibleEntries;

  static List<DeviceFile> _visible(
    FileDirectorySnapshot directory,
    String query,
    FileSort sort,
    bool ascending,
  ) {
    final search = query.toLowerCase();
    final entries = directory.entries
        .where((entry) => entry.name.toLowerCase().contains(search))
        .toList();
    bool isDirectory(DeviceFile entry) =>
        entry.metadata.type == DeviceFileType.directory || entry.directoryLink;
    entries.sort((a, b) {
      if (isDirectory(a) != isDirectory(b)) return isDirectory(a) ? -1 : 1;
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      final comparison = switch (sort) {
        FileSort.name => byName,
        FileSort.size => a.metadata.size.compareTo(b.metadata.size),
        FileSort.modified => a.metadata.modified.compareTo(b.metadata.modified),
      };
      final result = comparison == 0 ? byName : comparison;
      return ascending ? result : -result;
    });
    return List.unmodifiable(entries);
  }

  FileManagementState copyWith({
    FileDirectorySnapshot? directory,
    FileTaskSnapshot? tasks,
    String? query,
    FileSort? sort,
    bool? ascending,
  }) => FileManagementState(
    directory: directory ?? this.directory,
    tasks: tasks ?? this.tasks,
    query: query ?? this.query,
    sort: sort ?? this.sort,
    ascending: ascending ?? this.ascending,
    visibleEntries:
        directory == null && query == null && sort == null && ascending == null
        ? visibleEntries
        : null,
  );
}

final fileManagementProvider = NotifierProvider.autoDispose
    .family<FileManagementViewModel, FileManagementState, String>(
      FileManagementViewModel.new,
    );

class FileManagementViewModel extends Notifier<FileManagementState> {
  FileManagementViewModel(this.serial);
  final String serial;

  @override
  FileManagementState build() {
    final services = ref.watch(appServicesProvider);
    final files = services.files;
    final tasks = services.fileTasks;
    final directorySubscription = files.updates.listen((changed) {
      if (changed == serial) {
        state = state.copyWith(directory: files.snapshot(serial));
      }
    });
    final taskSubscription = tasks.updates.listen((changed) {
      if (changed == serial) {
        state = state.copyWith(tasks: tasks.snapshot(serial));
      }
    });
    ref.onDispose(() {
      unawaited(directorySubscription.cancel());
      unawaited(taskSubscription.cancel());
    });
    ref.listen(
      deviceViewModelProvider.select(
        (value) =>
            value.snapshot.available &&
            value.snapshot.find(serial)?.status == ConnectionStatus.connected,
      ),
      (_, available) {
        if (available) unawaited(files.refresh(serial));
      },
    );
    unawaited(
      Future<void>.microtask(() {
        if (ref.mounted) return files.refresh(serial);
      }),
    );
    return FileManagementState(
      directory: files.snapshot(serial),
      tasks: tasks.snapshot(serial),
    );
  }

  void search(String query) => state = state.copyWith(query: query);

  void sortBy(FileSort sort) => state = state.copyWith(sort: sort);

  void toggleSortDirection() =>
      state = state.copyWith(ascending: !state.ascending);

  Future<void> navigate(String path) =>
      ref.read(appServicesProvider).files.navigate(serial, path);

  Future<void> refresh() => ref.read(appServicesProvider).files.refresh(serial);

  Future<void> up() => navigate(p.posix.dirname(state.directory.path));

  Future<FileTask> prepareUpload(String localPath, String directory) => ref
      .read(appServicesProvider)
      .fileTasks
      .prepareTransfer(
        serial,
        FileAction.upload,
        localPath,
        FileRepository.childPath(directory, p.basename(localPath)),
      );

  Future<FileTask> prepareDownload(DeviceFile file, String localPath) => ref
      .read(appServicesProvider)
      .fileTasks
      .prepareTransfer(
        serial,
        FileAction.download,
        file.path,
        localPath,
        expectedSource: file.metadata,
      );

  void submit(FileTask task, {bool overwrite = false}) => ref
      .read(appServicesProvider)
      .fileTasks
      .enqueue(task, overwrite: overwrite);

  void mkdir(String directory, String name) {
    final target = FileRepository.childPath(directory, name);
    submit(
      FileTask(
        serial: serial,
        action: FileAction.mkdir,
        source: target,
        target: target,
      ),
    );
  }

  void rename(DeviceFile file, String name) {
    if (name == file.name) return;
    submit(
      FileTask(
        serial: serial,
        action: FileAction.rename,
        source: file.path,
        target: FileRepository.childPath(p.posix.dirname(file.path), name),
        sourceMetadata: file.metadata,
      ),
    );
  }

  void delete(DeviceFile file) => submit(
    FileTask(
      serial: serial,
      action: FileAction.delete,
      source: file.path,
      target: file.path,
      sourceMetadata: file.metadata,
    ),
  );

  void cancel(FileTask task) =>
      ref.read(appServicesProvider).fileTasks.cancel(task);
}
