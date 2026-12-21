import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/device.dart';
import '../view_models/device_view_model.dart';
import 'app_management_page.dart';
import 'custom_command_page.dart';
import 'file_management_page.dart';
import 'logcat_page.dart';
import 'remote_device_dialog.dart';

const _ink = Color(0xFF17252C);
const _muted = Color(0xFF657581);
const _line = Color(0xFFE3E8ED);
const _green = Color(0xFF19775C);

class DevicePage extends ConsumerStatefulWidget {
  const DevicePage({super.key});
  @override
  ConsumerState<DevicePage> createState() => _DevicePageState();
}

class _DevicePageState extends ConsumerState<DevicePage> {
  late final StreamSubscription<String> _notices;
  bool _devicesCollapsed = false;

  @override
  void initState() {
    super.initState();
    _notices = ref
        .read(appServicesProvider)
        .projections
        .notices
        .listen(_notice);
  }

  void _notice(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
    }
  }

  @override
  void dispose() {
    unawaited(_notices.cancel());
    super.dispose();
  }

  void _addRemote() => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => RemoteDeviceDialog(
      viewModel: ref.read(deviceViewModelProvider.notifier),
    ),
  );

  Future<void> _disconnect(String serial) async {
    try {
      await ref.read(deviceViewModelProvider.notifier).disconnect(serial);
    } catch (error) {
      _notice('断开失败：$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(deviceViewModelProvider);
    final viewModel = ref.read(deviceViewModelProvider.notifier);
    final device = state.snapshot.find(state.selectedSerial);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Container(
              height: 60,
              padding: const EdgeInsets.symmetric(horizontal: 21),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(bottom: BorderSide(color: _line)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 33,
                    height: 33,
                    decoration: BoxDecoration(
                      color: _green,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.android_rounded,
                      color: Colors.white,
                      size: 23,
                    ),
                  ),
                  const SizedBox(width: 11),
                  const Text(
                    '安卓调试助手',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => Scaffold(
                          appBar: AppBar(title: const Text('ADB 命令')),
                          body: const CustomCommandPage(),
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.terminal_rounded, size: 20),
                    label: const Text('ADB 命令'),
                  ),
                  const SizedBox(width: 12),
                  if (state.snapshot.available) ...[
                    const Icon(Icons.circle, size: 8, color: _green),
                    const SizedBox(width: 8),
                    const Text(
                      'ADB 已就绪',
                      style: TextStyle(fontSize: 12, color: _muted),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return Row(
                    children: [
                      SizedBox(
                        width: _devicesCollapsed
                            ? 48
                            : constraints.maxWidth < 760
                            ? 245
                            : 290,
                        child: _DeviceSidebar(
                          state: state,
                          collapsed: _devicesCollapsed,
                          onToggle: () => setState(
                            () => _devicesCollapsed = !_devicesCollapsed,
                          ),
                          onSelect: viewModel.select,
                          onRefresh: viewModel.refresh,
                          onAddRemote: _addRemote,
                          onDisconnect: _disconnect,
                          canDisconnect: viewModel.canDisconnect,
                        ),
                      ),
                      const VerticalDivider(
                        width: 1,
                        thickness: 1,
                        color: _line,
                      ),
                      Expanded(
                        child: DefaultTabController(
                          length: 5,
                          child: device == null
                              ? const _EmptyWorkspace()
                              : _Workspace(
                                  device: device,
                                  projection: state.projections[device.serial],
                                  available: state.snapshot.available,
                                  onProject: viewModel.projectSelected,
                                ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DeviceSidebar extends StatelessWidget {
  const _DeviceSidebar({
    required this.state,
    required this.collapsed,
    required this.onToggle,
    required this.onSelect,
    required this.onRefresh,
    required this.onAddRemote,
    required this.onDisconnect,
    required this.canDisconnect,
  });
  final DeviceViewState state;
  final bool collapsed;
  final VoidCallback onToggle;
  final ValueChanged<String> onSelect;
  final VoidCallback onRefresh;
  final VoidCallback onAddRemote;
  final ValueChanged<String> onDisconnect;
  final bool Function(String serial) canDisconnect;

  @override
  Widget build(BuildContext context) {
    final snapshot = state.snapshot;
    if (collapsed) {
      return ColoredBox(
        color: Colors.white,
        child: Column(
          children: [
            const SizedBox(height: 10),
            IconButton(
              tooltip: '展开设备列表（${snapshot.devices.length}）',
              onPressed: onToggle,
              icon: const Icon(Icons.keyboard_double_arrow_right_rounded),
            ),
            IconButton(
              tooltip: '刷新设备',
              onPressed: snapshot.loading ? null : onRefresh,
              icon: const Icon(Icons.refresh_rounded, size: 20),
            ),
            IconButton(
              tooltip: '添加远程设备',
              onPressed: onAddRemote,
              icon: const Icon(Icons.add, size: 20),
            ),
          ],
        ),
      );
    }
    return ColoredBox(
      color: Colors.white,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(17, 18, 12, 10),
            child: Row(
              children: [
                const Text(
                  '设备列表',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${snapshot.devices.length}',
                  style: const TextStyle(
                    color: _muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: snapshot.loading ? null : onRefresh,
                  tooltip: '刷新设备',
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                ),
                IconButton(
                  tooltip: '折叠设备列表',
                  onPressed: onToggle,
                  icon: const Icon(Icons.keyboard_double_arrow_left_rounded),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: OutlinedButton.icon(
              onPressed: onAddRemote,
              icon: const Icon(Icons.add, size: 19),
              label: const Text('添加远程设备'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
            ),
          ),
          const SizedBox(height: 15),
          if (snapshot.loading)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 18),
              child: LinearProgressIndicator(),
            ),
          if (snapshot.error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF1E6),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '设备状态暂不可用\n${snapshot.error}',
                  style: const TextStyle(
                    color: Color(0xFF91501B),
                    fontSize: 11,
                  ),
                ),
              ),
            ),
          Expanded(
            child: snapshot.devices.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(20),
                    child: Column(
                      children: [
                        SizedBox(height: 32),
                        Icon(Icons.usb_rounded, size: 28, color: _muted),
                        SizedBox(height: 12),
                        Text(
                          '暂无设备',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: _ink,
                          ),
                        ),
                        SizedBox(height: 7),
                        Text(
                          '用 USB 连接 Android 设备并开启 USB 调试，或添加远程设备。',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: _muted,
                            height: 1.5,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    itemCount: snapshot.devices.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 7),
                    itemBuilder: (context, index) {
                      final device = snapshot.devices[index];
                      return _DeviceRow(
                        device: device,
                        selected: device.serial == state.selectedSerial,
                        projection: state.projections[device.serial],
                        onSelect: () => onSelect(device.serial),
                        onDisconnect:
                            state.disconnectingSerial == null &&
                                device.kind == ConnectionKind.remote &&
                                canDisconnect(device.serial)
                            ? () => onDisconnect(device.serial)
                            : null,
                        disconnecting:
                            state.disconnectingSerial == device.serial,
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _DeviceRow extends StatelessWidget {
  const _DeviceRow({
    required this.device,
    required this.selected,
    required this.projection,
    required this.onSelect,
    required this.onDisconnect,
    required this.disconnecting,
  });
  final AndroidDevice device;
  final bool selected;
  final ProjectionStatus? projection;
  final VoidCallback onSelect;
  final VoidCallback? onDisconnect;
  final bool disconnecting;

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? const Color(0xFFEAF5F0) : Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
      side: BorderSide(color: selected ? const Color(0xFF9BC9B5) : _line),
    ),
    child: InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onSelect,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(11, 13, 3, 13),
        child: Row(
          children: [
            Icon(
              Icons.smartphone_rounded,
              size: 23,
              color: selected ? _green : _muted,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    device.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 7,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        _kindLabel(device.kind),
                        style: const TextStyle(color: _muted, fontSize: 11),
                      ),
                      _StatusIndicator(device: device),
                      if (projection != null)
                        const Tooltip(
                          message: '正在投屏',
                          child: Icon(
                            Icons.cast_connected,
                            size: 14,
                            color: _green,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            if (device.kind == ConnectionKind.remote)
              disconnecting
                  ? const Padding(
                      padding: EdgeInsets.all(11),
                      child: SizedBox(
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : IconButton(
                      tooltip: '断开连接',
                      onPressed: onDisconnect,
                      icon: const Icon(
                        Icons.link_off_rounded,
                        color: _muted,
                        size: 19,
                      ),
                    ),
          ],
        ),
      ),
    ),
  );
}

class _EmptyWorkspace extends StatelessWidget {
  const _EmptyWorkspace();
  @override
  Widget build(BuildContext context) => const Center(
    child: Padding(
      padding: EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.devices_rounded, size: 53, color: Color(0xFFB6C6CC)),
          SizedBox(height: 20),
          Text(
            '选择设备开始调试',
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w700,
              color: _ink,
            ),
          ),
          SizedBox(height: 9),
          Text(
            '连接设备后，在左侧列表中选择它。',
            textAlign: TextAlign.center,
            style: TextStyle(color: _muted),
          ),
        ],
      ),
    ),
  );
}

class _Workspace extends StatelessWidget {
  const _Workspace({
    required this.device,
    required this.projection,
    required this.available,
    required this.onProject,
  });
  final AndroidDevice device;
  final ProjectionStatus? projection;
  final bool available;
  final VoidCallback onProject;

  @override
  Widget build(BuildContext context) {
    final canProject = available && device.status == ConnectionStatus.connected;
    final projectionLabel = switch (projection) {
      ProjectionStatus.starting => '启动中',
      ProjectionStatus.running => '正在投屏',
      ProjectionStatus.stopping => '结束中',
      null => '投屏',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: const Color(0xFFE4F1EB),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(
                  Icons.smartphone_rounded,
                  color: _green,
                  size: 27,
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      device.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 9,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          _kindLabel(device.kind),
                          style: const TextStyle(color: _muted),
                        ),
                        _StatusIndicator(device: device),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: canProject && projection != ProjectionStatus.stopping
                    ? onProject
                    : null,
                icon: Icon(
                  projection != null
                      ? Icons.cast_connected_rounded
                      : Icons.cast_rounded,
                  size: 19,
                ),
                label: Text(projectionLabel),
              ),
            ],
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 20),
          child: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: '概览'),
              Tab(text: '应用管理'),
              Tab(text: '日志'),
              Tab(text: '文件管理'),
              Tab(text: '自定义命令'),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            children: [
              _DeviceOverview(device: device, available: available),
              AppManagementPage(
                key: ValueKey(device.serial),
                device: device,
                available: available,
              ),
              LogcatPage(
                key: ValueKey('log-${device.serial}'),
                device: device,
                available: available,
              ),
              FileManagementPage(
                key: ValueKey('files-${device.serial}'),
                device: device,
                available: available,
              ),
              CustomCommandPage(
                key: ValueKey('commands-${device.serial}'),
                device: device,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DeviceOverview extends ConsumerWidget {
  const _DeviceOverview({required this.device, required this.available});

  final AndroidDevice device;
  final bool available;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canProject = available && device.status == ConnectionStatus.connected;
    final AsyncValue<DeviceDetails?> details =
        device.status == ConnectionStatus.connected
        ? ref.watch(deviceDetailsProvider(device.serial))
        : const AsyncData<DeviceDetails?>(null);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const Text(
          '设备概览',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: _ink,
          ),
        ),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: _line),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: [
              _Detail(
                label: '设备型号',
                value: details.value?.model.isNotEmpty == true
                    ? details.value!.model
                    : device.name,
              ),
              const Divider(height: 1, color: _line),
              _Detail(
                label: 'Android 版本',
                value: details.isLoading && canProject
                    ? '读取中…'
                    : details.value?.androidVersion.isNotEmpty == true
                    ? details.value!.androidVersion
                    : '—',
              ),
              const Divider(height: 1, color: _line),
              _Detail(label: '序列号', value: device.serial),
              const Divider(height: 1, color: _line),
              _Detail(label: '连接方式', value: _kindLabel(device.kind)),
            ],
          ),
        ),
        if (details.hasError && canProject)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              children: [
                const Expanded(
                  child: Text('无法读取设备详情。', style: TextStyle(color: _muted)),
                ),
                TextButton(
                  onPressed: () =>
                      ref.invalidate(deviceDetailsProvider(device.serial)),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        if (!canProject)
          Padding(
            padding: const EdgeInsets.only(top: 20),
            child: Text(
              !available
                  ? '设备状态暂不可用，请刷新后重试。'
                  : switch (device.status) {
                      ConnectionStatus.unauthorized => '请在手机上确认 USB 调试授权后再投屏。',
                      ConnectionStatus.offline => '设备已离线，请检查连接。',
                      _ => '设备当前不可用于投屏。',
                    },
              style: const TextStyle(color: _muted),
            ),
          ),
      ],
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 15),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 105,
          child: Text(label, style: const TextStyle(color: _muted)),
        ),
        Expanded(
          child: SelectableText(
            value,
            style: const TextStyle(color: _ink, fontWeight: FontWeight.w500),
          ),
        ),
      ],
    ),
  );
}

class _StatusIndicator extends StatelessWidget {
  const _StatusIndicator({required this.device});
  final AndroidDevice device;
  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (device.status) {
      ConnectionStatus.connected => ('已连接', _green),
      ConnectionStatus.unauthorized => ('待授权', const Color(0xFFB86515)),
      ConnectionStatus.offline => ('离线', _muted),
      ConnectionStatus.unknown => (device.rawStatus, _muted),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.circle, size: 7, color: color),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            color: color,
            fontSize: 11,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

String _kindLabel(ConnectionKind kind) => switch (kind) {
  ConnectionKind.usb => 'USB',
  ConnectionKind.remote => '远程 ADB',
  ConnectionKind.emulator => '模拟器',
};
