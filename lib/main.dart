import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_joystick/flutter_joystick.dart';

const String udpIp = "192.168.68.134";
const int udpPort = 5476;
const double joystickDeadzone = 0.1;
const double sliderDeadzone = 5.0;
const int sendIntervalMs = 100;
const double joystickSensitivity = 500.0;
const int defaultValue = 1500;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Robot Controller',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        primarySwatch: Colors.blueGrey,
        scaffoldBackgroundColor: Colors.grey[900],
        appBarTheme: AppBarTheme(
          backgroundColor: Colors.grey[850],
          foregroundColor: Colors.white,
          elevation: 4,
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.blueGrey[700],
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
        sliderTheme: SliderThemeData(
          activeTrackColor: Colors.blueAccent[100],
          inactiveTrackColor: Colors.blueGrey[800],
          thumbColor: Colors.blueAccent,
          overlayColor: Colors.blueAccent.withAlpha(50),
        ),
        switchTheme: SwitchThemeData(
          thumbColor: MaterialStateProperty.resolveWith<Color?>((states) {
            if (states.contains(MaterialState.selected)) {
              return Colors.blueAccent;
            }
            return Colors.grey[600];
          }),
          trackColor: MaterialStateProperty.resolveWith<Color?>((states) {
            if (states.contains(MaterialState.selected)) {
              return Colors.blueAccent.withAlpha(100);
            }
            return Colors.grey[800];
          }),
        ),
        textTheme: const TextTheme(
          bodyLarge: TextStyle(color: Colors.white),
          bodyMedium: TextStyle(color: Colors.white70),
          titleMedium: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          labelStyle: TextStyle(color: Colors.blueAccent[100]),
          focusedBorder: OutlineInputBorder(
            borderSide: BorderSide(color: Colors.blueAccent),
          ),
          enabledBorder: OutlineInputBorder(
            borderSide: BorderSide(color: Colors.grey[700]!),
          ),
        ),
      ),
      home: const ControlScreen(),
    );
  }
}

class ControlScreen extends StatefulWidget {
  const ControlScreen({super.key});

  @override
  State<ControlScreen> createState() => _ControlScreenState();
}

class _ControlScreenState extends State<ControlScreen> {
  double _rightJoyX = 0.0;
  double _rightJoyY = 0.0;
  bool _joystickEnabled = false;

  RawDatagramSocket? _socket;
  Timer? _sendTimer;
  InternetAddress? _targetAddress;
  String _lastSentCommand = "N/A";

  @override
  void initState() {
    super.initState();
    _initializeUdp();
  }

  @override
  void dispose() {
    _sendTimer?.cancel();
    _socket?.close();
    super.dispose();
  }

  Future<void> _initializeUdp() async {
    try {
      _targetAddress = InternetAddress(udpIp);
      _socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      _startSendingData();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "UDP Initialization Failed: $e",
              style: const TextStyle(color: Colors.white),
            ),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  void _startSendingData() {
    if (_socket == null) {
      return;
    }
    if (_sendTimer?.isActive ?? false) {
      return;
    }
    _sendTimer = Timer.periodic(const Duration(milliseconds: sendIntervalMs), (
      timer,
    ) {
      _processAndSendData();
    });
  }

  int _mapJoyToMotor(double joyValue) {
    if (joyValue.abs() < joystickDeadzone) {
      return defaultValue;
    }
    double scaledValue =
        (joyValue.abs() - joystickDeadzone) / (1.0 - joystickDeadzone);
    if (joyValue < 0) {
      scaledValue = -scaledValue;
    }
    return (defaultValue + (scaledValue * joystickSensitivity))
        .clamp(1000, 2000)
        .toInt();
  }

  int _mapSliderToMotor(double sliderValue) {
    if ((sliderValue - defaultValue).abs() < sliderDeadzone) {
      return defaultValue;
    }
    return sliderValue.clamp(1000, 2000).toInt();
  }

  (int, int) _calculateMotorSpeeds(int rightXMapped, int rightYMapped) {
    double xNorm = (rightXMapped - 1500.0) / 500.0;
    double yNorm = (rightYMapped - 1500.0) / 500.0;

    double leftSpeedNorm = yNorm + xNorm;
    double rightSpeedNorm = yNorm - xNorm;

    int leftSpeed = (1500 + 500 * leftSpeedNorm).clamp(1000, 2000).toInt();
    int rightSpeed = (1500 + 500 * rightSpeedNorm).clamp(1000, 2000).toInt();

    const motorDeadzoneValue = 30;
    if ((leftSpeed - defaultValue).abs() < motorDeadzoneValue)
      leftSpeed = defaultValue;
    if ((rightSpeed - defaultValue).abs() < motorDeadzoneValue)
      rightSpeed = defaultValue;

    return (leftSpeed, rightSpeed);
  }

  void _processAndSendData() {
    if (_socket == null || _targetAddress == null) {
      return;
    }

    int rightX = defaultValue;
    int rightY = defaultValue;

    if (_joystickEnabled) {
      rightX = _mapJoyToMotor(_rightJoyX);
      rightY = _mapJoyToMotor(_rightJoyY * -1);
    }

    var (leftMotor, rightMotor) = _calculateMotorSpeeds(rightX, rightY);

    var currentValues = {'0': leftMotor, '1': rightMotor};

    final commandParts = <String>[];
    currentValues.forEach((id, currentValue) {
      commandParts.add("$currentValue");
    });
    String commandString = "J:[${commandParts.join(',')}]";

    try {
      List<int> data = utf8.encode(commandString);
      _socket?.send(data, _targetAddress!, udpPort);
      if (_lastSentCommand != commandString) {
        setState(() {
          _lastSentCommand = commandString;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _lastSentCommand = "Error: $e";
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Robot Controller')),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Text("Enable Joystick"),
                const SizedBox(width: 10),
                Switch(
                  value: _joystickEnabled,
                  onChanged: (value) {
                    setState(() {
                      _joystickEnabled = value;
                    });
                  },
                ),
              ],
            ),
            const SizedBox(height: 20),
            Expanded(
              child: Align(
                alignment: Alignment.center,
                child: Joystick(
                  mode: JoystickMode.all,
                  listener: (details) {
                    setState(() {
                      _rightJoyX = details.x;
                      _rightJoyY = details.y;
                    });
                  },
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              "Last Sent: $_lastSentCommand",
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }
}
