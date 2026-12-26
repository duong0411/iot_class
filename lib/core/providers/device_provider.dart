import 'dart:async';
import 'dart:convert';
import 'package:flutter/widgets.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/node_model.dart';
import '../services/mqtt_service.dart';
import '../services/node_service.dart';
import 'student_provider.dart';

class DeviceProvider extends ChangeNotifier with WidgetsBindingObserver {
  final MqttService _mqttService;
  final NodeService _nodeService = NodeService();
  StreamSubscription? _mqttSubscription;

  List<NodeModel> _nodes = [];
  List<NodeModel> get nodes => _nodes;
  MqttService get mqttService => _mqttService;

  final Map<String, Timer?> _watchdogs = {};
  final Map<String, DateTime> _userActionLock = {};

  bool get isMqttConnected => _mqttService.isConnected;

  static const String _cacheKeyPrefix = 'classroom_cache_';

  /// Mạch CLASSROOM_01 (esp32.ino) coi GPIO HIGH là BẬT nhưng relay thật kích mức thấp,
  /// nên lệnh gửi đi và trạng thái nhận về của đèn/quạt đều phải đảo lại.
  static String relayCommand(bool on) => on ? 'OFF' : 'ON';

  /// [mqtt] chỉ thay trong test.
  DeviceProvider({MqttService? mqtt}) : _mqttService = mqtt ?? MqttService() {
    _init();
  }

  Future<void> _init() async {
    WidgetsBinding.instance.addObserver(this);
    await _loadCachedState();
    _startClassroomWatchdog();
    _startStatusPolling();
    await fetchNodes();
    await _connectMqtt();
  }

  Future<void> _loadCachedState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      classroomTemp = prefs.getDouble('${_cacheKeyPrefix}temp') ?? classroomTemp;
      classroomHumi = prefs.getDouble('${_cacheKeyPrefix}humi') ?? classroomHumi;
      classroomLightStatus = prefs.getString('${_cacheKeyPrefix}light') ?? classroomLightStatus;
      classroomLightDark = prefs.getBool('${_cacheKeyPrefix}dark') ?? classroomLightDark;
      classroomFanState = prefs.getBool('${_cacheKeyPrefix}fan') ?? classroomFanState;
      classroomLedState = prefs.getBool('${_cacheKeyPrefix}led') ?? classroomLedState;
      classroomMode = prefs.getString('${_cacheKeyPrefix}mode') ?? classroomMode;
      final lastMs = prefs.getInt('${_cacheKeyPrefix}last_time');
      if (lastMs != null) {
        lastClassroomDataTime = DateTime.fromMillisecondsSinceEpoch(lastMs);
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _saveCachedState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('${_cacheKeyPrefix}temp', classroomTemp);
      await prefs.setDouble('${_cacheKeyPrefix}humi', classroomHumi);
      await prefs.setString('${_cacheKeyPrefix}light', classroomLightStatus);
      await prefs.setBool('${_cacheKeyPrefix}dark', classroomLightDark);
      await prefs.setBool('${_cacheKeyPrefix}fan', classroomFanState);
      await prefs.setBool('${_cacheKeyPrefix}led', classroomLedState);
      await prefs.setString('${_cacheKeyPrefix}mode', classroomMode);
      if (lastClassroomDataTime != null) {
        await prefs.setInt('${_cacheKeyPrefix}last_time', lastClassroomDataTime!.millisecondsSinceEpoch);
      }
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_mqttService.isConnected) {
        _connectMqtt();
      }
      requestClassroomStatus();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _saveCachedState();
    }
  }

  void _startStatusPolling() {
    _statusPollingTimer?.cancel();
    _statusPollingTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (_mqttService.isConnected) {
        requestClassroomStatus();
      }
    });
  }

  void requestClassroomStatus() {
    _mqttService.requestClassroomStatus();
  }

  Future<void> fetchNodes() async {
    _nodes = await _nodeService.getNodes();
    if (_mqttService.isConnected) {
      _mqttService.subscribeNodes(_nodes);
    }
    notifyListeners();
  }

  Future<void> _connectMqtt() async {
    final connected = await _mqttService.connect();
    if (connected) {
      _mqttSubscription?.cancel();
      _mqttSubscription = _mqttService.messages.listen((data) {
        _handleMqttMessage(data['topic']!, data['raw']!.toString());
      });
      _mqttService.subscribeNodes(_nodes);
      requestClassroomStatus();
      notifyListeners();
    } else {
      Timer(const Duration(seconds: 3), () {
        if (!_mqttService.isConnected) {
          _connectMqtt();
        }
      });
    }
  }

  Future<void> addNode(String name, String chipId, String templateType) async {
    final newNode = await _nodeService.createNode(name, chipId, templateType);
    if (newNode != null) {
      _nodes.add(newNode);
      _mqttService.subscribeNodes(_nodes);
      notifyListeners();
    }
  }

  Future<void> removeNode(String id) async {
    final success = await _nodeService.deleteNode(id);
    if (success) {
      _nodes.removeWhere((n) => n.id == id);
      _watchdogs[id]?.cancel();
      _watchdogs.remove(id);
      _mqttService.subscribeNodes(_nodes);
      notifyListeners();
    }
  }

  NodeModel? getNodeById(String id) {
    try {
      return _nodes.firstWhere((n) => n.id == id);
    } catch (_) {
      return null;
    }
  }

  void _resetWatchdog(String nodeId) {
    final nodeIndex = _nodes.indexWhere((n) => n.id == nodeId);
    if (nodeIndex == -1) return;

    if (!_nodes[nodeIndex].isOnline) {
      _nodes[nodeIndex].isOnline = true;
      notifyListeners();
    }

    _watchdogs[nodeId]?.cancel();
    _watchdogs[nodeId] = Timer(const Duration(seconds: 5), () {
      final idx = _nodes.indexWhere((n) => n.id == nodeId);
      if (idx != -1 && _nodes[idx].isOnline) {
        _nodes[idx].isOnline = false;
        notifyListeners();
      }
    });
  }

  // Classroom State Variables
  double classroomTemp = 0.0;
  double classroomHumi = 0.0;
  String classroomLightStatus = 'Đang đọc';
  bool classroomLightDark = false;
  bool classroomFanState = false;
  bool classroomLedState = false;
  String classroomMode = 'AUTO'; // chung cho cả đèn và quạt
  bool classroomDoorState = false;
  double classroomDoorAngle = 0.0;
  bool get isClassroomAuto => classroomMode == 'AUTO';
  StudentProvider? studentProvider;

  bool isClassroomDeviceOnline = false;
  bool _boardSaidOffline = false;
  DateTime? lastClassroomDataTime;
  Timer? _classroomWatchdogTimer;
  Timer? _statusPollingTimer;

  void attachStudentProvider(StudentProvider provider) {
    studentProvider = provider;
    _startClassroomWatchdog();
  }

  void _startClassroomWatchdog() {
    _classroomWatchdogTimer?.cancel();
    _classroomWatchdogTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final shouldBeOnline = isMqttConnected &&
          !_boardSaidOffline &&
          lastClassroomDataTime != null &&
          DateTime.now().difference(lastClassroomDataTime!).inSeconds <= 15;
      if (isClassroomDeviceOnline != shouldBeOnline) {
        isClassroomDeviceOnline = shouldBeOnline;
        notifyListeners();
      }
    });
  }

  bool _locked(String key) {
    final lastLock = _userActionLock[key];
    return lastLock != null && DateTime.now().difference(lastLock).inMilliseconds <= 1800;
  }

  bool _isOnValue(dynamic value) {
    final s = value.toString().toUpperCase();
    return s == 'ON' || s == '1' || s == 'TRUE' || s == 'OPEN';
  }

  String _modeValue(dynamic value) {
    return value.toString().toUpperCase().contains('MANUAL') ? 'MANUAL' : 'AUTO';
  }

  static final _classroomTopic =
      RegExp(r'^tele/(CLASSROOM_01|classroom_(temp|humi|light|led|fan|door|mode|rfid))/status$');

  @visibleForTesting
  void handleMessage(String topic, String payload) => _handleMqttMessage(topic, payload);

  void _handleMqttMessage(String topic, String payload) {
    // Trạng thái chế độ có thể do máy chủ gửi thay, nên không dùng để biết mạch còn sống.
    if (_classroomTopic.hasMatch(topic) && topic != 'tele/classroom_mode/status') {
      if (payload == 'offline') {
        isClassroomDeviceOnline = false;
        _boardSaidOffline = true;
        notifyListeners();
        return;
      }
      _boardSaidOffline = false;
      isClassroomDeviceOnline = true;
      lastClassroomDataTime = DateTime.now();
    }

    // Handle raw LWT and Heartbeat messages for other nodes
    if (payload == "online" || payload == "offline") {
      final isOnline = payload == "online";
      for (var node in _nodes) {
        if (node.chipId.isNotEmpty && topic.contains(node.chipId)) {
          if (isOnline) {
            _resetWatchdog(node.id);
          } else {
            node.isOnline = false;
            _watchdogs[node.id]?.cancel();
            notifyListeners();
          }
          break;
        }
      }
      return;
    }

    dynamic value;
    Map<String, dynamic>? jsonData;

    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map<String, dynamic>) {
        jsonData = decoded;
        value = decoded['value'] ?? decoded['val'] ?? decoded['data'] ?? decoded['state'] ?? decoded['status'] ?? decoded['uid'];
      } else {
        value = decoded;
      }
    } catch (_) {
      value = payload.trim();
    }
    value ??= payload.trim();

    bool classroomStateChanged = false;

    switch (topic) {
      case 'tele/classroom_temp/status':
        final parsed = double.tryParse(value.toString());
        if (parsed != null) {
          classroomTemp = parsed;
          classroomStateChanged = true;
        }
      case 'tele/classroom_humi/status':
        final parsed = double.tryParse(value.toString());
        if (parsed != null) {
          classroomHumi = parsed;
          classroomStateChanged = true;
        }
      case 'tele/classroom_light/status':
        classroomLightDark = value.toString().toUpperCase().startsWith('YEU');
        classroomLightStatus = classroomLightDark ? 'Yếu' : 'Tốt';
        classroomStateChanged = true;
      case 'tele/classroom_mode/status':
        if (!_locked('mode')) {
          classroomMode = _modeValue(value);
          classroomStateChanged = true;
        }
      case 'tele/classroom_led/status':
        if (!_locked('led')) {
          classroomLedState = !_isOnValue(value);
          classroomStateChanged = true;
        }
      case 'tele/classroom_fan/status':
        if (!_locked('fan')) {
          classroomFanState = !_isOnValue(value);
          classroomStateChanged = true;
        }
      case 'tele/classroom_door/status':
        if (!_locked('door')) {
          classroomDoorAngle = double.tryParse(value.toString()) ?? 0;
          classroomDoorState = classroomDoorAngle > 0;
          if (!classroomDoorState) _doorHeld = false;
          classroomStateChanged = true;
        }
      case 'tele/classroom_rfid/status':
        final uid = (jsonData?['uid'] ?? value).toString();
        // Mạch luôn mở cửa khi đọc được thẻ, rồi tự đóng sau 3 giây.
        if (uid.isNotEmpty) studentProvider?.handleRFIDScanned(uid, doorOpened: true);
        classroomStateChanged = true;
    }

    if (classroomStateChanged) {
      _saveCachedState();
      notifyListeners();
      return;
    }

    try {
      for (int i = 0; i < _nodes.length; i++) {
        final node = _nodes[i];
        if (node.chipId.isNotEmpty && topic.contains(node.chipId)) {
          _resetWatchdog(node.id);

          bool stateChanged = false;

          if (topic.endsWith('_temp_livingroom/status')) {
            node.state['temperature'] = (value is num) ? value.toDouble() : double.tryParse(value.toString()) ?? node.state['temperature'];
            stateChanged = true;
          } else if (topic.endsWith('_humi_living_room/status')) {
            node.state['humidity'] = (value is num) ? value.toDouble() : double.tryParse(value.toString()) ?? node.state['humidity'];
            stateChanged = true;
          } else if (topic.endsWith('_led1/status')) {
            node.state['light'] = (value.toString().toUpperCase() == "ON");
            stateChanged = true;
          } else if (topic.endsWith('_fan_livingroom/status')) {
            node.state['fan'] = (value.toString().toUpperCase() == "ON");
            stateChanged = true;
          } else if (topic.endsWith('_door_livingroom1/status')) {
            final double angle = (value is num) ? value.toDouble() : double.tryParse(value.toString()) ?? 0;
            node.state['doorAngle'] = angle;
            node.state['door'] = angle > 0;
            stateChanged = true;
          }

          if (stateChanged) {
            notifyListeners();
          }
          break;
        }
      }
    } catch (e) {
    }
  }

  // ─── Actions: Smart Classroom ESP32 ─────────────────────────────────────
  void setClassroomMode(bool auto) {
    classroomMode = auto ? 'AUTO' : 'MANUAL';
    _userActionLock['mode'] = DateTime.now();
    _mqttService.publish('cmnd/classroom_mode/POWER', classroomMode, qos: MqttQos.atMostOnce);
    _saveCachedState();
    notifyListeners();
  }

  void toggleClassroomLed() {
    classroomLedState = !classroomLedState;
    _setRelay('led', classroomLedState);
  }

  void toggleClassroomFan() {
    classroomFanState = !classroomFanState;
    _setRelay('fan', classroomFanState);
  }

  void _setRelay(String device, bool on) {
    // Bấm công tắc là điều khiển tay; ở chế độ tự động cảm biến sẽ giành lại ngay.
    if (isClassroomAuto) setClassroomMode(false);
    _userActionLock[device] = DateTime.now();
    _mqttService.publish('cmnd/classroom_$device/POWER', relayCommand(on), qos: MqttQos.atMostOnce);
    _saveCachedState();
    notifyListeners();
  }

  Timer? _doorTimer;

  /// Cửa được mở bằng nút trong app: giữ nguyên cho đến khi có người đóng.
  bool _doorHeld = false;

  void toggleClassroomDoor() {
    _doorTimer?.cancel();
    _doorHeld = !classroomDoorState;
    _setDoor(!classroomDoorState);
  }

  void _setDoor(bool open) {
    classroomDoorState = open;
    classroomDoorAngle = open ? 90 : 0;
    _userActionLock['door'] = DateTime.now();
    _mqttService.publish('cmnd/classroom_door/POWER', open ? 'ON' : 'OFF', qos: MqttQos.atMostOnce);
    notifyListeners();
  }

  /// Mở cửa sau khi nhận diện khuôn mặt rồi tự đóng sau 5 giây.
  /// Trả về false khi mạch đang mất kết nối: không xếp hàng lệnh mở cửa để tránh cửa tự mở về sau.
  bool openDoorForAttendance() {
    if (!isMqttConnected || !isClassroomDeviceOnline) return false;
    if (_doorHeld) return true;
    // Luôn gửi lệnh mở và lệnh đóng: lệnh mở làm mạch bỏ hẹn giờ tự đóng của lượt quẹt thẻ.
    _setDoor(true);
    _doorTimer?.cancel();
    _doorTimer = Timer(const Duration(seconds: 5), () => _setDoor(false));
    return true;
  }

  // ─── Actions: Bếp & Khách ─────────────────────────────────────────────────
  void toggleKitchenLight(String nodeId) {
    final node = getNodeById(nodeId);
    if (node == null || !node.isOnline) return;
    final newState = !node.light;
    node.state['light'] = newState;
    _mqttService.publishCommand(node.chipId, 'led1', newState ? "ON" : "OFF");
    _nodeService.updateNodeState(node.id, node.state);
    notifyListeners();
  }

  void toggleKitchenFan(String nodeId) {
    final node = getNodeById(nodeId);
    if (node == null || !node.isOnline) return;
    final newState = !node.fan;
    node.state['fan'] = newState;
    _mqttService.publishCommand(node.chipId, 'fan_livingroom', newState ? "ON" : "OFF");
    _nodeService.updateNodeState(node.id, node.state);
    notifyListeners();
  }

  void toggleKitchenDoor(String nodeId) {
    final node = getNodeById(nodeId);
    if (node == null || !node.isOnline) return;
    final newState = !node.door;
    node.state['door'] = newState;
    node.state['doorAngle'] = newState ? 90.0 : 0.0;
    _mqttService.publishCommand(node.chipId, 'door_livingroom1', newState ? "ON" : "OFF");
    _nodeService.updateNodeState(node.id, node.state);
    notifyListeners();
  }

  void toggleClothesDryer(String nodeId) {
    final node = getNodeById(nodeId);
    if (node == null || !node.isOnline) return;
    final newState = !node.clothesDryer;
    node.state['clothesDryer'] = newState;
    node.state['clothesDryerAngle'] = newState ? 90.0 : 0.0;
    _mqttService.publishCommand(node.chipId, 'dryer_livingroom', newState ? "ON" : "OFF");
    _nodeService.updateNodeState(node.id, node.state);
    notifyListeners();
  }

  void setKitchenDoorAngle(String nodeId, double angle) {
    final node = getNodeById(nodeId);
    if (node == null || !node.isOnline) return;
    node.state['doorAngle'] = angle;
    node.state['door'] = angle > 0;
    _mqttService.publishCommand(node.chipId, 'door_livingroom1', angle.toStringAsFixed(0));
    _nodeService.updateNodeState(node.id, node.state);
    notifyListeners();
  }

  void setClothesDryerAngle(String nodeId, double angle) {
    final node = getNodeById(nodeId);
    if (node == null || !node.isOnline) return;
    node.state['clothesDryerAngle'] = angle;
    node.state['clothesDryer'] = angle > 0;
    _mqttService.publishCommand(node.chipId, 'dryer_livingroom', angle.toStringAsFixed(0));
    _nodeService.updateNodeState(node.id, node.state);
    notifyListeners();
  }

  // ─── Actions: Phòng Ngủ ───────────────────────────────────────────────────
  void toggleBedroomLight(String nodeId) {
    final node = getNodeById(nodeId);
    if (node == null || !node.isOnline) return;
    final newState = !node.bedroomLight;
    node.state['bedroomLight'] = newState;
    _mqttService.publishCommand(node.chipId, 'led_bedroom', newState ? "ON" : "OFF");
    _nodeService.updateNodeState(node.id, node.state);
    notifyListeners();
  }

  void toggleBedroomFan(String nodeId) {
    final node = getNodeById(nodeId);
    if (node == null || !node.isOnline) return;
    final newState = !node.bedroomFan;
    node.state['bedroomFan'] = newState;
    _mqttService.publishCommand(node.chipId, 'fan_bedroom', newState ? "ON" : "OFF");
    _nodeService.updateNodeState(node.id, node.state);
    notifyListeners();
  }

  void toggleCurtain(String nodeId) {
    final node = getNodeById(nodeId);
    if (node == null || !node.isOnline) return;
    final newState = !node.curtain;
    node.state['curtain'] = newState;
    node.state['curtainAngle'] = newState ? 90.0 : 0.0;
    _mqttService.publishCommand(node.chipId, 'curtain', newState ? "ON" : "OFF");
    _nodeService.updateNodeState(node.id, node.state);
    notifyListeners();
  }

  void setCurtainAngle(String nodeId, double angle) {
    final node = getNodeById(nodeId);
    if (node == null || !node.isOnline) return;
    node.state['curtainAngle'] = angle;
    node.state['curtain'] = angle > 0;
    _mqttService.publishCommand(node.chipId, 'curtain', angle.toStringAsFixed(0));
    _nodeService.updateNodeState(node.id, node.state);
    notifyListeners();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _statusPollingTimer?.cancel();
    _doorTimer?.cancel();
    _classroomWatchdogTimer?.cancel();
    _mqttSubscription?.cancel();
    for (var timer in _watchdogs.values) {
      timer?.cancel();
    }
    _mqttService.disconnect();
    super.dispose();
  }
}

