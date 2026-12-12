// File: lib/core_link/z_debug/debug_screen.dart

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'debug_provider.dart';

class ZDebugSection extends StatefulWidget {
  const ZDebugSection({
    super.key,
    this.title = 'Debug Log',
    this.maxHeight = 320,
  });

  final String title;
  final double maxHeight;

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
    _readLog();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _readLog() async {
    setState(() => _isLoading = true);
    final content = await DebugProvider.instance.readLogs();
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

    return Card(
      margin: const EdgeInsets.all(12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: _copyLog,
                  tooltip: 'Copy log',
                  icon: const Icon(Icons.copy, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _isLoading ? null : _readLog,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Read Log'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isLoading ? null : _deleteLog,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Delete Log'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              height: widget.maxHeight,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF111318),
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
                    fontSize: 12,
                    color: Color(0xFFE5E7EB),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}