// File: lib/core_link/z_debug/debug_screen.dart

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'debug_provider.dart';

class ZDebugSection extends StatefulWidget {
  const ZDebugSection({
    super.key,
    this.title = 'Debug Log',
  });

  final String title;

  @override
  State<ZDebugSection> createState() => _ZDebugSectionState();
}

class _ZDebugSectionState extends State<ZDebugSection> {
  static const String _emptyLogMessage = '(Chưa có log)';

  String _logContent = '';
  bool _isLoading = false;
  final ScrollController _scrollController = ScrollController();

  late final List<({String label, Future<String> Function() loader})>
  _logActions = [
    (label: 'Text', loader: DebugProvider.instance.readLogOnlyText),
    (label: 'File', loader: DebugProvider.instance.readLogOnlyFile),
    (label: 'Time', loader: DebugProvider.instance.readLogOnlyTime),
    (label: 'Full', loader: DebugProvider.instance.readLogFullLine),
  ];

  @override
  void initState() {
    super.initState();
    _loadLog(DebugProvider.instance.readLogOnlyText);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadLog(Future<String> Function() reader) async {
    setState(() => _isLoading = true);
    final content = await reader();
    if (!mounted) return;

    setState(() {
      _logContent = content.isEmpty ? _emptyLogMessage : content;
      _isLoading = false;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      }
    });
  }

  Future<void> _deleteLog() async {
    setState(() => _isLoading = true);
    await DebugProvider.instance.deleteLogs();
    if (!mounted) return;

    setState(() {
      _logContent = _emptyLogMessage;
      _isLoading = false;
    });
  }

  Future<void> _copyLog() async {
    await Clipboard.setData(ClipboardData(text: _logContent));
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Đã copy log vào clipboard')),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!kDebugLogFile) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final action in _logActions)
              ElevatedButton.icon(
                onPressed: _isLoading ? null : () => _loadLog(action.loader),
                label: Text(action.label),
              ),
            IconButton(
              onPressed: _copyLog,
              tooltip: 'Copy log',
              icon: const Icon(Icons.copy),
            ),
            Expanded(
              child:
              OutlinedButton.icon(
                onPressed: _isLoading ? null : _deleteLog,
                label: const Text('Del'),
              ),
            ),
          ],
        ),
        Container(
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: BorderRadius.circular(8),
          ),
          child: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : SingleChildScrollView(
            controller: _scrollController,
            child: SelectableText(
              _logContent,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 10,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ],
    );
  }
}