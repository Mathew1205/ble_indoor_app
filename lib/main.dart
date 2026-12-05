import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

void main() {
  runApp(const BleIndoorApp());
}

class BleIndoorApp extends StatelessWidget {
  const BleIndoorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BLE Indoor Positioning',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: Colors.indigo,
        useMaterial3: true,
      ),
      home: const IndoorHomePage(),
    );
  }
}

class NodeAnchor {
  final int id;
  final String label;
  final Offset position; // Grid coordinates (0..8, 0..8)

  const NodeAnchor({
    required this.id,
    required this.label,
    required this.position,
  });
}

class NodeTelemetry {
  final int id;
  final String name;
  final int rawRssi;
  final double filteredRssi;
  final double distanceMeters;
  final double angleX;
  final double angleY;
  final double tempC;
  final DateTime lastSeen;

  const NodeTelemetry({
    required this.id,
    required this.name,
    required this.rawRssi,
    required this.filteredRssi,
    required this.distanceMeters,
    required this.angleX,
    required this.angleY,
    required this.tempC,
    required this.lastSeen,
  });
}

class IndoorHomePage extends StatefulWidget {
  const IndoorHomePage({super.key});

  @override
  State<IndoorHomePage> createState() => _IndoorHomePageState();
}

class _IndoorHomePageState extends State<IndoorHomePage> {
  static const int companyId = 0x02FF;
  static const int rssiWindowSize = 6;

  // Fixed anchor positions matching Do an 2026 (8x8 grid)
  static const List<NodeAnchor> anchors = [
    NodeAnchor(id: 1, label: 'Node 1', position: Offset(0, 8)),
    NodeAnchor(id: 2, label: 'Node 2', position: Offset(8, 8)),
    NodeAnchor(id: 3, label: 'Node 3', position: Offset(8, 0)),
  ];

  final Map<int, List<int>> _rssiBuffers = {1: [], 2: [], 3: []};
  final Map<int, NodeTelemetry> _nodes = {};

  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<bool>? _isScanningSub;
  Timer? _simTimer;

  bool _isScanning = false;
  bool _isSimulating = false;
  bool _useTrilateration = true;

  // Calibration parameters: d = 10 ^ ((A - RSSI) / (10 * n))
  double _txPowerAt1m = -59.0;
  double _pathLossN = 2.5;
  double _simTick = 0.0;

  @override
  void initState() {
    super.initState();
    _isScanningSub = FlutterBluePlus.isScanning.listen((scanning) {
      if (mounted) {
        setState(() => _isScanning = scanning);
      }
    });
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    _isScanningSub?.cancel();
    _simTimer?.cancel();
    FlutterBluePlus.stopScan();
    super.dispose();
  }

  Future<void> _toggleScan() async {
    if (_isSimulating) {
      _toggleSimulation();
    }

    if (_isScanning) {
      await FlutterBluePlus.stopScan();
      await _scanSub?.cancel();
      _scanSub = null;
      return;
    }

    _scanSub?.cancel();
    _scanSub = FlutterBluePlus.scanResults.listen(_onScanResults);

    try {
      await FlutterBluePlus.startScan(
        continuousUpdates: true,
        removeIfGone: const Duration(seconds: 6),
        androidUsesFineLocation: true,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi quét BLE: $e')),
        );
      }
    }
  }

  void _toggleSimulation() {
    if (_isScanning) {
      FlutterBluePlus.stopScan();
    }
    if (_isSimulating) {
      _simTimer?.cancel();
      _simTimer = null;
      setState(() => _isSimulating = false);
      return;
    }

    setState(() => _isSimulating = true);
    _simTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      _simTick += 0.25;
      // Simulate user walking smoothly inside the 8x8 map
      final double ux = 4.0 + 2.5 * cos(_simTick);
      final double uy = 4.0 + 2.5 * sin(_simTick * 0.8);

      for (final anchor in anchors) {
        final double d = (Offset(ux, uy) - anchor.position).distance.clamp(0.4, 12.0);
        final int fakeRssi = (_txPowerAt1m - 10 * _pathLossN * log(d) / ln10).round();
        _updateNode(
          nodeId: anchor.id,
          name: 'MPU_Node${anchor.id} (Sim)',
          rssi: fakeRssi,
          angleX: 12.5 * sin(_simTick + anchor.id),
          angleY: -8.3 * cos(_simTick + anchor.id),
          tempC: 28.5 + 0.4 * anchor.id + 0.2 * sin(_simTick),
        );
      }
      if (mounted) setState(() {});
    });
  }

  void _onScanResults(List<ScanResult> results) {
    bool updated = false;

    for (final r in results) {
      final manuf = r.advertisementData.manufacturerData;
      if (!manuf.containsKey(companyId)) continue;

      final payload = manuf[companyId]!;
      if (payload.length < 7) continue;

      final int nodeId = payload[0];
      if (nodeId < 1 || nodeId > 3) continue;

      final double angleX = _bytesToInt16(payload[1], payload[2]) / 100.0;
      final double angleY = _bytesToInt16(payload[3], payload[4]) / 100.0;
      final double tempC = _bytesToInt16(payload[5], payload[6]) / 100.0;
      final String name = r.advertisementData.advName.isNotEmpty
          ? r.advertisementData.advName
          : 'MPU_Node$nodeId';

      _updateNode(
        nodeId: nodeId,
        name: name,
        rssi: r.rssi,
        angleX: angleX,
        angleY: angleY,
        tempC: tempC,
      );
      updated = true;
    }

    if (updated && mounted) {
      setState(() {});
    }
  }

  int _bytesToInt16(int lo, int hi) {
    int raw = ((hi & 0xFF) << 8) | (lo & 0xFF);
    if (raw >= 0x8000) raw -= 0x10000;
    return raw;
  }

  void _updateNode({
    required int nodeId,
    required String name,
    required int rssi,
    required double angleX,
    required double angleY,
    required double tempC,
  }) {
    final buf = _rssiBuffers[nodeId]!;
    buf.add(rssi);
    if (buf.length > rssiWindowSize) {
      buf.removeAt(0);
    }
    final double avgRssi = buf.reduce((a, b) => a + b) / buf.length;
    final double dist = _rssiToDistance(avgRssi);

    _nodes[nodeId] = NodeTelemetry(
      id: nodeId,
      name: name,
      rawRssi: rssi,
      filteredRssi: avgRssi,
      distanceMeters: dist,
      angleX: angleX,
      angleY: angleY,
      tempC: tempC,
      lastSeen: DateTime.now(),
    );
  }

  double _rssiToDistance(double rssi) {
    return pow(10.0, (_txPowerAt1m - rssi) / (10.0 * _pathLossN)).toDouble();
  }

  Offset? _estimateUserPosition() {
    final n1 = _nodes[1];
    final n2 = _nodes[2];
    final n3 = _nodes[3];
    if (n1 == null || n2 == null || n3 == null) return null;

    final p1 = anchors[0].position;
    final p2 = anchors[1].position;
    final p3 = anchors[2].position;

    final d1 = n1.distanceMeters;
    final d2 = n2.distanceMeters;
    final d3 = n3.distanceMeters;

    if (_useTrilateration) {
      // Linearized 2x2 system: A*x + B*y = C, D*x + E*y = F
      final double a = 2 * (p2.dx - p1.dx);
      final double b = 2 * (p2.dy - p1.dy);
      final double c = d1 * d1 -
          d2 * d2 -
          p1.dx * p1.dx +
          p2.dx * p2.dx -
          p1.dy * p1.dy +
          p2.dy * p2.dy;

      final double d = 2 * (p3.dx - p1.dx);
      final double e = 2 * (p3.dy - p1.dy);
      final double f = d1 * d1 -
          d3 * d3 -
          p1.dx * p1.dx +
          p3.dx * p3.dx -
          p1.dy * p1.dy +
          p3.dy * p3.dy;

      final double det = a * e - b * d;
      if (det.abs() > 1e-6) {
        final double x = (c * e - b * f) / det;
        final double y = (a * f - c * d) / det;
        return Offset(x.clamp(0.0, 8.0), y.clamp(0.0, 8.0));
      }
    }

    // Weighted Centroid fallback (or selected mode)
    final double w1 = 1.0 / max(d1 * d1, 0.04);
    final double w2 = 1.0 / max(d2 * d2, 0.04);
    final double w3 = 1.0 / max(d3 * d3, 0.04);
    final double wSum = w1 + w2 + w3;

    final double x = (w1 * p1.dx + w2 * p2.dx + w3 * p3.dx) / wSum;
    final double y = (w1 * p1.dy + w2 * p2.dy + w3 * p3.dy) / wSum;
    return Offset(x.clamp(0.0, 8.0), y.clamp(0.0, 8.0));
  }

  String _mapToRoom(Offset? pos) {
    if (pos == null) return 'Chờ đủ 3 Node BLE...';
    if (pos.dx < 4.0 && pos.dy < 4.0) return 'Phòng 1';
    if (pos.dx >= 4.0 && pos.dy < 4.0) return 'Phòng 2';
    if (pos.dx >= 4.0 && pos.dy >= 4.0) return 'Phòng 3';
    return 'Phòng 4';
  }

  @override
  Widget build(BuildContext context) {
    final Offset? userPos = _estimateUserPosition();
    final String currentRoom = _mapToRoom(userPos);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Định vị BLE & MPU6050'),
        actions: [
          IconButton(
            tooltip: _isSimulating ? 'Tắt mô phỏng' : 'Mô phỏng 3 Node',
            icon: Icon(_isSimulating ? Icons.stop_circle : Icons.play_lesson),
            onPressed: _toggleSimulation,
          ),
          IconButton(
            tooltip: _isScanning ? 'Dừng quét BLE' : 'Quét BLE',
            icon: Icon(_isScanning ? Icons.bluetooth_searching : Icons.bluetooth),
            onPressed: _toggleScan,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          // Status Banner
          Card(
            color: Theme.of(context).colorScheme.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.my_location, size: 28),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Vị trí: $currentRoom',
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                        Text(
                          userPos == null
                              ? 'Đã nhận ${_nodes.length}/3 node (ID 0x02FF)'
                              : 'Tọa độ: (${userPos.dx.toStringAsFixed(2)}, ${userPos.dy.toStringAsFixed(2)})',
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: _toggleScan,
                    icon: Icon(_isScanning ? Icons.stop : Icons.radar),
                    label: Text(_isScanning ? 'Dừng' : 'Quét'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Indoor Map (CustomPainter)
          AspectRatio(
            aspectRatio: 1,
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: CustomPaint(
                  painter: IndoorMapPainter(
                    anchors: anchors,
                    nodes: _nodes,
                    userPos: userPos,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Algorithm & Calibration controls
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Thuật toán định vị',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: true, label: Text('Trilateration')),
                          ButtonSegment(value: false, label: Text('Centroid')),
                        ],
                        selected: {_useTrilateration},
                        onSelectionChanged: (val) {
                          setState(() => _useTrilateration = val.first);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text('RSSI tại 1m (A): ${_txPowerAt1m.toStringAsFixed(0)} dBm'),
                  Slider(
                    value: _txPowerAt1m,
                    min: -80,
                    max: -40,
                    divisions: 40,
                    onChanged: (v) => setState(() => _txPowerAt1m = v),
                  ),
                  Text('Hệ số môi trường (n): ${_pathLossN.toStringAsFixed(1)}'),
                  Slider(
                    value: _pathLossN,
                    min: 1.5,
                    max: 4.0,
                    divisions: 25,
                    onChanged: (v) => setState(() => _pathLossN = v),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // 3 Node Telemetry Cards
          const Text(
            'Dữ liệu cảm biến MPU6050 từ 3 Node',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const SizedBox(height: 6),
          ...anchors.map((anchor) => _buildNodeCard(anchor, _nodes[anchor.id])),
        ],
      ),
    );
  }

  Widget _buildNodeCard(NodeAnchor anchor, NodeTelemetry? data) {
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: data != null ? Colors.green : Colors.grey.shade400,
          child: Text('N${anchor.id}', style: const TextStyle(color: Colors.white)),
        ),
        title: Text(
          data?.name ?? '${anchor.label} (Chưa kết nối)',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: data == null
            ? Text('Vị trí cố định: (${anchor.position.dx.toInt()}, ${anchor.position.dy.toInt()})')
            : Text(
                'AngleX: ${data.angleX.toStringAsFixed(2)}°  |  '
                'AngleY: ${data.angleY.toStringAsFixed(2)}°\n'
                'Temp: ${data.tempC.toStringAsFixed(2)} °C  |  '
                'RSSI: ${data.filteredRssi.toStringAsFixed(1)} dBm  |  '
                'd ≈ ${data.distanceMeters.toStringAsFixed(2)} m',
              ),
        isThreeLine: data != null,
      ),
    );
  }
}

class IndoorMapPainter extends CustomPainter {
  final List<NodeAnchor> anchors;
  final Map<int, NodeTelemetry> nodes;
  final Offset? userPos;

  IndoorMapPainter({
    required this.anchors,
    required this.nodes,
    required this.userPos,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const double maxCoord = 8.0;
    const double pad = 22.0;
    final double mapSize = min(size.width, size.height) - pad * 2;
    final Offset origin = Offset(pad, pad);

    Offset toCanvas(Offset grid) {
      final double cx = origin.dx + (grid.dx / maxCoord) * mapSize;
      // Flip Y so (0, 0) is bottom-left as in Do an 2026
      final double cy = origin.dy + ((maxCoord - grid.dy) / maxCoord) * mapSize;
      return Offset(cx, cy);
    }

    // 1. Grid lines (0..8)
    final gridPaint = Paint()
      ..color = Colors.grey.shade300
      ..strokeWidth = 1;
    for (int i = 0; i <= 8; i++) {
      final pStartX = toCanvas(Offset(i.toDouble(), 0));
      final pEndX = toCanvas(Offset(i.toDouble(), maxCoord));
      canvas.drawLine(pStartX, pEndX, gridPaint);

      final pStartY = toCanvas(Offset(0, i.toDouble()));
      final pEndY = toCanvas(Offset(maxCoord, i.toDouble()));
      canvas.drawLine(pStartY, pEndY, gridPaint);

      _drawText(canvas, '$i', Offset(pStartX.dx - 4, origin.dy + mapSize + 4),
          fontSize: 10, color: Colors.black54);
      _drawText(canvas, '$i', Offset(origin.dx - 16, pStartY.dy - 6),
          fontSize: 10, color: Colors.black54);
    }

    // 2. Room borders (4 quadrants)
    final roomPaint = Paint()
      ..color = Colors.black87
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    canvas.drawRect(Rect.fromLTWH(origin.dx, origin.dy, mapSize, mapSize), roomPaint);
    canvas.drawLine(toCanvas(const Offset(4, 0)), toCanvas(const Offset(4, 8)), roomPaint);
    canvas.drawLine(toCanvas(const Offset(0, 4)), toCanvas(const Offset(8, 4)), roomPaint);

    // Room labels
    _drawText(canvas, 'Phòng 1', toCanvas(const Offset(1.3, 2.2)),
        fontSize: 13, bold: true, color: Colors.black54);
    _drawText(canvas, 'Phòng 2', toCanvas(const Offset(5.3, 2.2)),
        fontSize: 13, bold: true, color: Colors.black54);
    _drawText(canvas, 'Phòng 3', toCanvas(const Offset(5.3, 6.2)),
        fontSize: 13, bold: true, color: Colors.black54);
    _drawText(canvas, 'Phòng 4', toCanvas(const Offset(1.3, 6.2)),
        fontSize: 13, bold: true, color: Colors.black54);

    // 3. Draw 3 BLE Nodes
    final nodePaint = Paint()..color = Colors.green.shade600;
    final rangePaint = Paint()
      ..color = Colors.green.withValues(alpha: 0.15)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    for (final anchor in anchors) {
      final pos = toCanvas(anchor.position);
      final telemetry = nodes[anchor.id];
      if (telemetry != null) {
        final double radiusPx = (telemetry.distanceMeters / maxCoord) * mapSize;
        canvas.drawCircle(pos, radiusPx, rangePaint);
      }
      canvas.drawCircle(pos, 10, nodePaint);
      _drawText(canvas, 'N${anchor.id}', pos + const Offset(-7, -6),
          fontSize: 10, bold: true, color: Colors.white);
    }

    // 4. Draw User Position
    if (userPos != null) {
      final uCanvas = toCanvas(userPos!);
      canvas.drawCircle(
        uCanvas,
        14,
        Paint()..color = Colors.red.withValues(alpha: 0.25),
      );
      canvas.drawCircle(uCanvas, 8, Paint()..color = Colors.red);
      _drawText(
        canvas,
        '(${userPos!.dx.toStringAsFixed(1)}, ${userPos!.dy.toStringAsFixed(1)})',
        uCanvas + const Offset(-20, 10),
        fontSize: 11,
        bold: true,
        color: Colors.red.shade800,
      );
    }
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset offset, {
    double fontSize = 12,
    bool bold = false,
    Color color = Colors.black,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: bold ? FontWeight.bold : FontWeight.normal,
          color: color,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout();
    tp.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant IndoorMapPainter oldDelegate) => true;
}
