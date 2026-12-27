import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

class TableOccupancyScreen extends StatefulWidget {
  const TableOccupancyScreen({super.key});

  @override
  State<TableOccupancyScreen> createState() => _TableOccupancyScreenState();
}

class _TableOccupancyScreenState extends State<TableOccupancyScreen> {
  // Backend base URL. 'localhost' is correct for a physical device that
  // has `adb reverse tcp:3000 tcp:3000` running, and for desktop/web runs.
  // On the Android EMULATOR, change this to http://10.0.2.2:3000 via the
  // settings icon in the app bar (10.0.2.2 is the emulator's alias for the
  // host machine and does not resolve on a real phone).
  String _backendUrl = 'http://localhost:3000';
  
  Map<String, dynamic>? _occupancyData;
  bool _isLoading = true;
  String? _error;
  Timer? _timer;
  final TextEditingController _urlController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _urlController.text = _backendUrl;
    _fetchOccupancy();
    // Auto-refresh every 10 seconds
    _timer = Timer.periodic(const Duration(seconds: 10), (timer) {
      _fetchOccupancy(isRefresh: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _showUrlDialog() async {
    await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Backend URL'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Enter your computer\'s IP or ngrok URL:'),
            const SizedBox(height: 8),
            TextField(
              controller: _urlController,
              decoration: const InputDecoration(
                hintText: 'http://192.168.1.x:3000',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              setState(() {
                _backendUrl = _urlController.text;
                _isLoading = true;
                _error = null;
              });
              Navigator.pop(context);
              _fetchOccupancy();
            },
            child: const Text('Save & Reload'),
          ),
        ],
      ),
    );
  }

  Future<void> _fetchOccupancy({bool isRefresh = false}) async {
    if (!isRefresh) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      debugPrint('Fetching from: $_backendUrl/api/occupancy');
      final response = await http.get(Uri.parse('$_backendUrl/api/occupancy'))
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final jsonResponse = json.decode(response.body);
        if (jsonResponse['success'] == true) {
          if (mounted) {
            setState(() {
              _occupancyData = jsonResponse['data'];
              _isLoading = false;
              _error = null;
            });
          }
        } else {
          throw Exception('API returned success: false');
        }
      } else {
        throw Exception('Failed to load data: ${response.statusCode}');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _onRefresh() async {
    await _fetchOccupancy(isRefresh: true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Table Availability'),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: _showUrlDialog,
            tooltip: 'Configure Backend URL',
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20.0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.error_outline, size: 48, color: Colors.red),
                        const SizedBox(height: 16),
                        Text(
                          'Connection Error',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.grey),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Current URL: $_backendUrl',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 24),
                        ElevatedButton(
                          onPressed: () => _fetchOccupancy(),
                          child: const Text('Retry'),
                        ),
                        TextButton(
                          onPressed: _showUrlDialog,
                          child: const Text('Change Backend URL'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _onRefresh,
                  child: ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      const SizedBox(height: 20),
                      _buildCard(
                        label: 'Occupied',
                        value: _occupancyData?['occupied']?.toString() ?? '0',
                        color: Colors.redAccent,
                      ),
                      const SizedBox(height: 15),
                      _buildCard(
                        label: 'Vacant',
                        value: _occupancyData?['vacant']?.toString() ?? '0',
                        color: Colors.green,
                      ),
                      const SizedBox(height: 15),
                      _buildCard(
                        label: 'Total Tables',
                        value: _occupancyData?['total']?.toString() ?? '0',
                        color: Colors.blue,
                      ),
                      const SizedBox(height: 30),
                      if (_occupancyData?['lastUpdated'] != null)
                        Text(
                          'Last updated: ${DateFormat.jms().format(DateTime.parse(_occupancyData!['lastUpdated']).toLocal())}',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
    );
  }

  Widget _buildCard({required String label, required String value, required Color color}) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
        border: Border(
          left: BorderSide(
            color: color,
            width: 4,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 16,
              color: Colors.grey,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: const TextStyle(
              fontSize: 48,
              fontWeight: FontWeight.bold,
              color: Colors.black87,
            ),
          ),
        ],
      ),
    );
  }
}
