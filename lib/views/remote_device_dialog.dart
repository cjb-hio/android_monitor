import 'package:flutter/material.dart';

import '../view_models/device_view_model.dart';

class RemoteDeviceDialog extends StatefulWidget {
  const RemoteDeviceDialog({super.key, required this.viewModel});
  final DeviceViewModel viewModel;

  @override
  State<RemoteDeviceDialog> createState() => _RemoteDeviceDialogState();
}

class _RemoteDeviceDialogState extends State<RemoteDeviceDialog> {
  final _address = TextEditingController();
  late final Future<List<String>> _recent;
  bool _connecting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _recent = widget.viewModel.recentAddresses();
  }

  Future<void> _connect() async {
    if (_connecting) return;
    setState(() {
      _connecting = true;
      _error = null;
    });
    try {
      await widget.viewModel.connect(_address.text);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _connecting = false;
        _error = '$error';
      });
    }
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_connecting,
      child: AlertDialog(
        title: const Text('添加远程设备'),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('输入设备已有的 ADB 地址，端口可省略（默认 5555）。'),
                const SizedBox(height: 18),
                TextField(
                  controller: _address,
                  autofocus: true,
                  enabled: !_connecting,
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  onSubmitted: (_) => _connect(),
                  decoration: InputDecoration(
                    labelText: 'IP 地址或 IP:端口',
                    hintText: '192.168.1.10',
                    border: const OutlineInputBorder(),
                    errorText: _error,
                    errorMaxLines: 4,
                  ),
                ),
                FutureBuilder<List<String>>(
                  future: _recent,
                  builder: (context, snapshot) {
                    final addresses = snapshot.data ?? [];
                    if (addresses.isEmpty) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '最近连接',
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              for (final address in addresses)
                                ActionChip(
                                  label: Text(address),
                                  onPressed: _connecting
                                      ? null
                                      : () {
                                          setState(() {
                                            _address.text = address;
                                            _error = null;
                                          });
                                        },
                                ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _connecting ? null : () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: _connecting ? null : _connect,
            child: _connecting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('连接'),
          ),
        ],
      ),
    );
  }
}
