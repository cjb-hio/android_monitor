enum DeviceFileType {
  file('文件'),
  directory('目录'),
  link('符号链接'),
  special('特殊文件');

  const DeviceFileType(this.label);
  final String label;
}

typedef FileMetadata = ({
  DeviceFileType type,
  int size,
  DateTime modified,
  String identity,
});

typedef DeviceFile = ({
  String name,
  String path,
  FileMetadata metadata,
  bool directoryLink,
});

class FileDirectorySnapshot {
  const FileDirectorySnapshot({
    this.path = '/sdcard',
    this.entries = const [],
    this.loaded = false,
    this.loading = false,
    this.error,
  });

  final String path;
  final List<DeviceFile> entries;
  final bool loaded;
  final bool loading;
  final String? error;
}

enum FileAction {
  upload('上传'),
  download('下载'),
  mkdir('新建目录'),
  rename('重命名'),
  delete('删除');

  const FileAction(this.label);
  final String label;

  bool get isTransfer => this == upload || this == download;
}

class FileTask {
  const FileTask({
    required this.serial,
    required this.action,
    required this.source,
    required this.target,
    this.sourceMetadata,
    this.targetMetadata,
  });

  final String serial;
  final FileAction action;
  final String source;
  final String target;
  final FileMetadata? sourceMetadata;
  final FileMetadata? targetMetadata;
}

enum FileTaskStatus {
  queued('等待中'),
  running('执行中'),
  transferring('传输中'),
  committing('正在校验并保存'),
  succeeded('成功'),
  failed('失败'),
  cancelled('已取消');

  const FileTaskStatus(this.label);
  final String label;

  bool get canCancel =>
      this == queued || this == running || this == transferring;
}

typedef FileTaskResult = ({
  FileTask task,
  FileTaskStatus status,
  int? transferred,
  String? message,
});

class FileTaskSnapshot {
  const FileTaskSnapshot({
    this.active,
    this.queued = const [],
    this.results = const [],
  });

  final FileTaskResult? active;
  final List<FileTaskResult> queued;
  final List<FileTaskResult> results;
}
