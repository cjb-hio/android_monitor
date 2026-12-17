enum ConnectionStatus { connected, unauthorized, offline, unknown }

enum ConnectionKind { usb, remote, emulator }

typedef AndroidDevice = ({
  String serial,
  String name,
  ConnectionStatus status,
  ConnectionKind kind,
  String rawStatus,
});

typedef DeviceDetails = ({String model, String androidVersion});

class DeviceSnapshot {
  const DeviceSnapshot({
    this.devices = const [],
    this.error,
    this.loading = false,
  });

  final List<AndroidDevice> devices;
  final String? error;
  final bool loading;

  bool get available => !loading && error == null;

  AndroidDevice? find(String? serial) {
    if (serial == null) return null;
    for (final device in devices) {
      if (device.serial == serial) return device;
    }
    return null;
  }
}

enum ProjectionStatus { starting, running, stopping }
