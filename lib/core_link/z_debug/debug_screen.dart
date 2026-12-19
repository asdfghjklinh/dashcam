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
  String _logContent = '';
  bool _isLoading = false;
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _readLogOnlyText();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _readLogFullLine() async {
    setState(() => _isLoading = true);
    final content = await DebugProvider.instance.readLogFullLine();
    if (!mounted) return;
    setState(() {
      _logContent = content.isEmpty ? '(Chưa có log)' : content;
      _isLoading = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      }
    });
  }

  Future<void> _readLogOnlyTime() async {
    setState(() => _isLoading = true);
    final content = await DebugProvider.instance.readLogOnlyTime();
    if (!mounted) return;
    setState(() {
      _logContent = content.isEmpty ? '(Chưa có log)' : content;
      _isLoading = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      }
    });
  }

  Future<void> _readLogOnlyText() async {
    setState(() => _isLoading = true);
    final content = await DebugProvider.instance.readLogOnlyText();
    if (!mounted) return;
    setState(() {
      _logContent = content.isEmpty ? '(Chưa có log)' : content;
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
      _logContent = '(Chưa có log)';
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
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _isLoading ? null : _readLogOnlyText,
                label: const Text('Text'),
              ),
            ),
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _isLoading ? null : _readLogOnlyTime,
                label: const Text('Time'),
              ),
            ),
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _isLoading ? null : _readLogFullLine,
                label: const Text('Full'),
              ),
            ),
            IconButton(
              onPressed: _copyLog,
              tooltip: 'Copy log',
              icon: const Icon(Icons.copy, size: 20),
            ),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _isLoading ? null : _deleteLog,
                label: const Text('Delete'),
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