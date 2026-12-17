typedef InstalledApp = ({
  String packageName,
  String? versionCode,
  bool isSystem,
  int? uid,
});

typedef InstalledApps = ({int userId, List<InstalledApp> apps});

class AppCatalogSnapshot {
  const AppCatalogSnapshot({this.data, this.loading = false, this.error});

  final InstalledApps? data;
  final bool loading;
  final String? error;
}

enum AppFilter { user, system, all }

enum AppAction {
  install('安装 APK'),
  launch('启动'),
  stop('停止'),
  uninstall('卸载'),
  clearData('清除数据');

  const AppAction(this.label);
  final String label;
}

typedef AppTask = ({
  String serial,
  int userId,
  AppAction action,
  String target,
});

typedef AppTaskResult = ({AppTask task, String? error});

class AppTaskSnapshot {
  const AppTaskSnapshot({
    this.active,
    this.queued = 0,
    this.results = const [],
  });

  final AppTask? active;
  final int queued;
  final List<AppTaskResult> results;

  bool get busy => active != null || queued > 0;
}
