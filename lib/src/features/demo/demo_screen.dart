import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../theme/app_theme.dart';

class DemoScreen extends StatefulWidget {
  const DemoScreen({super.key});

  @override
  State<DemoScreen> createState() => _DemoScreenState();
}

class _DemoScreenState extends State<DemoScreen> {
  Timer? _timer;
  Map<String, dynamic>? _occupancyData;
  bool _isLoading = true;
  String? _error;

  // Backend base URL.
  //
  // 10.0.2.2 only resolves inside the Android EMULATOR (it's a special
  // alias to the host machine) - it does NOT work on a real phone.
  //
  // On a physical device connected over USB, run this once per debug
  // session on your PC:
  //   adb reverse tcp:3000 tcp:3000
  // That forwards the phone's own localhost:3000 to the Spring Boot
  // service running on your PC, so 'localhost' below just works - no
  // Wi-Fi, firewall rules, or IP address hunting required.
  //
  // If you'd rather connect over Wi-Fi instead of USB, replace this with
  // 'http://<your-pc-lan-ip>:3000' (find the IP with `ipconfig`) and make
  // sure the phone and PC are on the same network and port 3000 is allowed
  // through Windows Firewall.
  String get _baseUrl => 'http://localhost:3000';

  @override
  void initState() {
    super.initState();
    _fetchData();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      _fetchData();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _fetchData() async {
    try {
      final response = await http.get(
        Uri.parse('$_baseUrl/api/occupancy?restaurantId=demo-restaurant-123'),
      );

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['success'] == true) {
          if (mounted) {
            setState(() {
              _occupancyData = json['data'];
              _isLoading = false;
              _error = null;
            });
          }
        } else {
           throw Exception(json['error'] ?? 'Unknown error');
        }
      } else {
        // Try to parse error details
        try {
          final json = jsonDecode(response.body);
          throw Exception('${json['error']}: ${json['details']}');
        } catch (_) {
          throw Exception('Failed to load data: ${response.statusCode}');
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Live Occupancy Demo'),
        backgroundColor: AppColors.primaryRed,
        foregroundColor: Colors.white,
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isLoading && _occupancyData == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null && _occupancyData == null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, size: 48, color: Colors.red),
            const SizedBox(height: 16),
            Text('Error: $_error'),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _fetchData,
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    final occupied = _occupancyData?['occupied'] ?? 0;
    final vacant = _occupancyData?['vacant'] ?? 0;
    final total = _occupancyData?['total'] ?? 3;
    final lastUpdated = _occupancyData?['lastUpdated'];

    return Padding(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildStatusCard(
            title: 'Total Tables',
            value: total.toString(),
            icon: Icons.table_restaurant,
            color: Colors.blue,
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _buildStatusCard(
                  title: 'Occupied',
                  value: occupied.toString(),
                  icon: Icons.people,
                  color: Colors.red,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: _buildStatusCard(
                  title: 'Vacant',
                  value: vacant.toString(),
                  icon: Icons.check_circle_outline,
                  color: Colors.green,
                ),
              ),
            ],
          ),
          const SizedBox(height: 32),
          Text(
            'Last Updated: ${lastUpdated ?? 'Never'}',
            style: Theme.of(context).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
          const Spacer(),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16.0),
              child: Text(
                'Play the video "test.mp4" to see these numbers change in real-time.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusCard({
    required String title,
    required String value,
    required IconData icon,
    required Color color,
  }) {
    return Card(
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          children: [
            Icon(icon, size: 48, color: color),
            const SizedBox(height: 16),
            Text(
              value,
              style: const TextStyle(
                fontSize: 48,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              title,
              style: TextStyle(
                fontSize: 16,
                color: Colors.grey[600],
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
