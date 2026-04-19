import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;

const String _baseUrl = String.fromEnvironment(
  'BASE_URL',
  defaultValue: 'http://192.0.0.4:3006',
);

const Duration _statusPollingInterval = Duration(milliseconds: 3000);
const Duration _syncDebounceDelay = Duration(milliseconds: 220);

const List<_ColorPreset> _colorPresets = <_ColorPreset>[
  _ColorPreset('Warm', Color(0xFFFFC37A)),
  _ColorPreset('Daylight', Color(0xFFFFF1D7)),
  _ColorPreset('Ocean', Color(0xFF38BDF8)),
  _ColorPreset('Forest', Color(0xFF34D399)),
  _ColorPreset('Sunset', Color(0xFFFF7A59)),
  _ColorPreset('Party', Color(0xFFEF5CFF)),
];

void main() {
  runApp(const BulbApp());
}

class BulbApp extends StatelessWidget {
  const BulbApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Smart Home',
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF080D17),
        textTheme: GoogleFonts.manropeTextTheme(),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0EA5E9),
          brightness: Brightness.dark,
        ),
      ),
      home: const BulbControllerPage(),
    );
  }
}

class BulbState {
  const BulbState({
    required this.isOn,
    required this.brightness,
    required this.red,
    required this.green,
    required this.blue,
  });

  final bool isOn;
  final double brightness;
  final int red;
  final int green;
  final int blue;

  static const BulbState fallback = BulbState(
    isOn: false,
    brightness: 100,
    red: 255,
    green: 255,
    blue: 255,
  );

  factory BulbState.fromApi(Map<String, dynamic> json) {
    final bool parsedStatus = _toStatus(
      json['status'],
      fallback: fallback.isOn,
    );
    final int parsedBrightness = _toInt(
      json['brightness'],
      fallback: fallback.brightness.round(),
      min: 0,
      max: 100,
    );

    final Map<String, dynamic>? rgb = json['rgb'] is Map<String, dynamic>
        ? json['rgb'] as Map<String, dynamic>
        : json['rgb'] is Map
        ? Map<String, dynamic>.from(json['rgb'] as Map)
        : null;

    return BulbState(
      isOn: parsedStatus,
      brightness: parsedBrightness.toDouble(),
      red: _toInt(
        rgb?['r'] ?? rgb?['red'],
        fallback: fallback.red,
        min: 0,
        max: 255,
      ),
      green: _toInt(
        rgb?['g'] ?? rgb?['green'],
        fallback: fallback.green,
        min: 0,
        max: 255,
      ),
      blue: _toInt(
        rgb?['b'] ?? rgb?['blue'],
        fallback: fallback.blue,
        min: 0,
        max: 255,
      ),
    );
  }

  BulbState copyWith({
    bool? isOn,
    double? brightness,
    int? red,
    int? green,
    int? blue,
  }) {
    return BulbState(
      isOn: isOn ?? this.isOn,
      brightness: (brightness ?? this.brightness).clamp(0.0, 100.0).toDouble(),
      red: (red ?? this.red).clamp(0, 255).toInt(),
      green: (green ?? this.green).clamp(0, 255).toInt(),
      blue: (blue ?? this.blue).clamp(0, 255).toInt(),
    );
  }

  Color get rgbColor => Color.fromARGB(255, red, green, blue);

  String get hex {
    final String r = red.toRadixString(16).padLeft(2, '0').toUpperCase();
    final String g = green.toRadixString(16).padLeft(2, '0').toUpperCase();
    final String b = blue.toRadixString(16).padLeft(2, '0').toUpperCase();
    return '#$r$g$b';
  }

  Map<String, dynamic> toApiPayload() {
    return <String, dynamic>{
      'status': isOn ? 'on' : 'off',
      'brightness': brightness.round(),
      'rgb': <String, int>{'r': red, 'g': green, 'b': blue},
    };
  }

  static bool _toStatus(dynamic value, {required bool fallback}) {
    if (value is bool) {
      return value;
    }
    if (value is num) {
      return value != 0;
    }
    if (value is String) {
      final String normalized = value.trim().toLowerCase();
      if (<String>{'on', 'true', '1', 'yes', 'active'}.contains(normalized)) {
        return true;
      }
      if (<String>{
        'off',
        'false',
        '0',
        'no',
        'inactive',
      }.contains(normalized)) {
        return false;
      }
    }
    return fallback;
  }

  static int _toInt(
    dynamic value, {
    required int fallback,
    required int min,
    required int max,
  }) {
    int? resolved;
    if (value is int) {
      resolved = value;
    } else if (value is double) {
      resolved = value.round();
    } else if (value is String) {
      resolved = int.tryParse(value.trim());
    }
    return (resolved ?? fallback).clamp(min, max).toInt();
  }
}

class BulbApiException implements Exception {
  const BulbApiException(this.message, {this.shouldMarkOffline = false});

  final String message;
  final bool shouldMarkOffline;

  @override
  String toString() {
    return message;
  }
}

class CloudBulbApi {
  CloudBulbApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Uri get _statusUri => Uri.parse('$_baseUrl/bulb/status');

  Future<BulbState> fetchBulbState() async {
    try {
      final http.Response response = await _client
          .get(_statusUri)
          .timeout(const Duration(seconds: 5));
      return _decodeBulbState(response);
    } on TimeoutException {
      throw const BulbApiException(
        'Connection timeout while reading bulb state.',
        shouldMarkOffline: true,
      );
    } catch (error) {
      if (error is BulbApiException) {
        rethrow;
      }
      throw const BulbApiException(
        'Cannot reach backend server.',
        shouldMarkOffline: true,
      );
    }
  }

  Future<BulbState> saveBulbState(BulbState next) async {
    try {
      final http.Response response = await _client
          .post(
            _statusUri,
            headers: <String, String>{'Content-Type': 'application/json'},
            body: jsonEncode(next.toApiPayload()),
          )
          .timeout(const Duration(seconds: 5));
      return _decodeBulbState(response);
    } on TimeoutException {
      throw const BulbApiException(
        'Connection timeout while updating bulb.',
        shouldMarkOffline: true,
      );
    } catch (error) {
      if (error is BulbApiException) {
        rethrow;
      }
      throw const BulbApiException(
        'Cannot reach backend server.',
        shouldMarkOffline: true,
      );
    }
  }

  void dispose() {
    _client.close();
  }

  BulbState _decodeBulbState(http.Response response) {
    Map<String, dynamic> body = <String, dynamic>{};

    if (response.body.trim().isNotEmpty) {
      try {
        final dynamic decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          body = decoded;
        } else if (decoded is Map) {
          body = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }

    if (response.statusCode == 200) {
      return BulbState.fromApi(body);
    }

    final String errorMessage = _extractErrorMessage(
      body: body,
      statusCode: response.statusCode,
    );
    final bool shouldMarkOffline = response.statusCode >= 500;
    throw BulbApiException(errorMessage, shouldMarkOffline: shouldMarkOffline);
  }

  String _extractErrorMessage({
    required Map<String, dynamic> body,
    required int statusCode,
  }) {
    final dynamic explicitError = body['error'];
    if (explicitError is String && explicitError.trim().isNotEmpty) {
      return explicitError.trim();
    }

    final dynamic status = body['status'];
    if (status is String && status.toLowerCase() == 'error') {
      return 'Server error. Try again in a moment.';
    }

    return 'Request failed with status $statusCode.';
  }
}

class BulbControllerPage extends StatefulWidget {
  const BulbControllerPage({super.key});

  @override
  State<BulbControllerPage> createState() => _BulbControllerPageState();
}

class _BulbControllerPageState extends State<BulbControllerPage>
    with SingleTickerProviderStateMixin {
  final CloudBulbApi _api = CloudBulbApi();

  BulbState _state = BulbState.fallback;
  bool _isBootstrapping = true;
  bool _isOnline = true;
  bool _isSyncing = false;
  bool _resyncQueued = false;
  Timer? _pollTimer;
  Timer? _syncDebounce;

  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1700),
      lowerBound: 0.965,
      upperBound: 1.03,
    )..repeat(reverse: true);
    unawaited(_bootstrap());
    _pollTimer = Timer.periodic(
      _statusPollingInterval,
      (_) => _refreshFromApi(),
    );
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _syncDebounce?.cancel();
    _api.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    await _refreshFromApi(showLoader: true);
  }

  Future<void> _refreshFromApi({bool showLoader = false}) async {
    if (_isSyncing || (_syncDebounce?.isActive ?? false)) {
      return;
    }

    if (showLoader && mounted) {
      setState(() {
        _isBootstrapping = true;
      });
    }

    try {
      final BulbState remote = await _api.fetchBulbState();
      if (!mounted) {
        return;
      }
      setState(() {
        _state = remote;
        _isOnline = true;
        _isBootstrapping = false;
      });
    } on BulbApiException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isOnline = !error.shouldMarkOffline;
        _isBootstrapping = false;
      });
      if (showLoader) {
        _showSnack(error.message);
      }
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isOnline = false;
        _isBootstrapping = false;
      });
    }
  }

  void _applyLocalState(BulbState next, {bool immediateSync = false}) {
    setState(() {
      _state = next;
    });
    _queueSync(immediate: immediateSync);
  }

  void _queueSync({bool immediate = false}) {
    _syncDebounce?.cancel();

    if (immediate) {
      unawaited(_pushStateToApi());
      return;
    }

    _syncDebounce = Timer(_syncDebounceDelay, () {
      unawaited(_pushStateToApi());
    });
  }

  Future<void> _pushStateToApi() async {
    if (_isBootstrapping) {
      return;
    }

    if (_isSyncing) {
      _resyncQueued = true;
      return;
    }

    final bool wasOnline = _isOnline;
    final BulbState snapshot = _state;

    setState(() {
      _isSyncing = true;
    });

    try {
      final BulbState saved = await _api.saveBulbState(snapshot);
      if (!mounted) {
        return;
      }
      setState(() {
        _state = saved;
        _isOnline = true;
      });
    } on BulbApiException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isOnline = !error.shouldMarkOffline;
      });
      if (wasOnline || !error.shouldMarkOffline) {
        _showSnack(error.message);
      }
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isOnline = false;
      });
      if (wasOnline) {
        _showSnack('Could not sync changes. Please try again.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSyncing = false;
        });
        if (_resyncQueued) {
          _resyncQueued = false;
          unawaited(_pushStateToApi());
        }
      }
    }
  }

  void _showSnack(String message) {
    if (!mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  void _setPower(bool value) {
    _applyLocalState(_state.copyWith(isOn: value), immediateSync: true);
  }

  void _setBrightness(double value) {
    _applyLocalState(_state.copyWith(brightness: value));
  }

  void _setRed(double value) {
    _applyLocalState(_state.copyWith(red: value.round()));
  }

  void _setGreen(double value) {
    _applyLocalState(_state.copyWith(green: value.round()));
  }

  void _setBlue(double value) {
    _applyLocalState(_state.copyWith(blue: value.round()));
  }

  int _channel8(double channel) {
    return (channel * 255.0).round().clamp(0, 255).toInt();
  }

  void _setPresetColor(Color color) {
    _applyLocalState(
      _state.copyWith(
        red: _channel8(color.r),
        green: _channel8(color.g),
        blue: _channel8(color.b),
      ),
    );
  }

  bool _isPresetSelected(Color color) {
    return _state.red == _channel8(color.r) &&
        _state.green == _channel8(color.g) &&
        _state.blue == _channel8(color.b);
  }

  Color get _effectiveLightColor {
    final HSLColor hsl = HSLColor.fromColor(_state.rgbColor);
    final double lightness = (0.22 + (_state.brightness / 100.0) * 0.46)
        .clamp(0.0, 1.0)
        .toDouble();
    final double saturation = (0.25 + hsl.saturation * 0.75)
        .clamp(0.0, 1.0)
        .toDouble();
    return hsl.withLightness(lightness).withSaturation(saturation).toColor();
  }

  double get _glowOpacity {
    if (!_state.isOn) {
      return 0;
    }
    final double intensity = (_state.brightness / 100.0)
        .clamp(0.0, 1.0)
        .toDouble();
    return (0.2 + intensity * 0.75).clamp(0.0, 1.0).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final Size screen = MediaQuery.sizeOf(context);
    final bool isWide = screen.width >= 930;

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF060B15), Color(0xFF0E1725), Color(0xFF0A101A)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              children: [
                _buildHeader(),
                const SizedBox(height: 14),
                Expanded(
                  child: _isBootstrapping
                      ? const Center(child: CircularProgressIndicator())
                      : LayoutBuilder(
                          builder:
                              (
                                BuildContext context,
                                BoxConstraints constraints,
                              ) {
                                return SingleChildScrollView(
                                  physics: const BouncingScrollPhysics(),
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      minHeight: constraints.maxHeight,
                                    ),
                                    child: isWide
                                        ? Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Expanded(
                                                child: _buildPreviewPanel(
                                                  isWide: true,
                                                ),
                                              ),
                                              const SizedBox(width: 16),
                                              Expanded(
                                                child: _buildControlsPanel(),
                                              ),
                                            ],
                                          )
                                        : Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.stretch,
                                            children: [
                                              _buildPreviewPanel(isWide: false),
                                              const SizedBox(height: 16),
                                              _buildControlsPanel(),
                                            ],
                                          ),
                                  ),
                                );
                              },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final String statusText = !_isOnline
        ? 'Offline'
        : _isSyncing
        ? 'Syncing'
        : 'Live';

    final Color statusColor = !_isOnline
        ? const Color(0xFFEF4444)
        : _isSyncing
        ? const Color(0xFFF59E0B)
        : const Color(0xFF34D399);

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Smart Light Studio',
                style: GoogleFonts.outfit(
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  letterSpacing: 0.2,
                ),
              ),
              Text(
                'Power, brightness and RGB in one place',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.72),
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: statusColor.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: statusColor.withValues(alpha: 0.48)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.circle, size: 9, color: statusColor),
              const SizedBox(width: 8),
              Text(
                statusText,
                style: TextStyle(
                  color: statusColor,
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPreviewPanel({required bool isWide}) {
    final Color lightColor = _effectiveLightColor;
    final double bulbSize = isWide ? 320 : 245;

    return _GlassCard(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Living Room Lamp',
            style: GoogleFonts.outfit(
              color: Colors.white,
              fontWeight: FontWeight.w600,
              fontSize: 21,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            _state.isOn ? 'Light is active' : 'Light is off',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.68),
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: isWide ? 390 : 300,
            child: Stack(
              alignment: Alignment.center,
              children: [
                AnimatedOpacity(
                  opacity: _state.isOn ? 1 : 0,
                  duration: const Duration(milliseconds: 450),
                  curve: Curves.easeOut,
                  child: Container(
                    width: bulbSize * 1.45,
                    height: bulbSize * 1.45,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          lightColor.withValues(alpha: 0.7 * _glowOpacity),
                          lightColor.withValues(alpha: 0.24 * _glowOpacity),
                          Colors.transparent,
                        ],
                        stops: const [0, 0.42, 1],
                      ),
                    ),
                  ),
                ),
                AnimatedBuilder(
                  animation: _pulseController,
                  builder: (BuildContext context, Widget? child) {
                    final double pulseScale = _state.isOn
                        ? _pulseController.value
                        : 1;
                    return Transform.scale(
                      scale: pulseScale,
                      child: AnimatedOpacity(
                        opacity: _state.isOn ? 1 : 0,
                        duration: const Duration(milliseconds: 280),
                        child: ColorFiltered(
                          colorFilter: ColorFilter.mode(
                            lightColor.withValues(alpha: 0.92),
                            BlendMode.modulate,
                          ),
                          child: Image.asset(
                            'assets/bulb_glowing.png',
                            width: bulbSize,
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                    );
                  },
                ),
                AnimatedOpacity(
                  opacity: _state.isOn ? 1 : 0.35,
                  duration: const Duration(milliseconds: 350),
                  child: Image.asset(
                    'assets/bulb.png',
                    width: bulbSize * 0.86,
                    fit: BoxFit.contain,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _StatChip(
                  icon: Icons.bolt_rounded,
                  label: 'Power',
                  value: _state.isOn ? 'On' : 'Off',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _StatChip(
                  icon: Icons.wb_sunny_rounded,
                  label: 'Brightness',
                  value: '${_state.brightness.round()}%',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _StatChip(
                  icon: Icons.palette_rounded,
                  label: 'Color',
                  value: _state.hex,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildControlsPanel() {
    return _GlassCard(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Controls',
            style: GoogleFonts.outfit(
              color: Colors.white,
              fontWeight: FontWeight.w600,
              fontSize: 21,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Fine tune the mood in real time',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.68),
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 16),
          _buildPowerTile(),
          const SizedBox(height: 18),
          Text(
            'Brightness',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.95),
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 7,
              activeTrackColor: _effectiveLightColor,
              inactiveTrackColor: Colors.white.withValues(alpha: 0.14),
              thumbColor: Colors.white,
              overlayColor: _effectiveLightColor.withValues(alpha: 0.16),
            ),
            child: Slider(
              value: _state.brightness,
              min: 0,
              max: 100,
              divisions: 100,
              label: '${_state.brightness.round()}%',
              onChanged: _setBrightness,
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '0%',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.58)),
              ),
              Text(
                '${_state.brightness.round()}%',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.9),
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                '100%',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.58)),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Text(
                'RGB Mixer',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.95),
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _state.rgbColor,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.45),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _state.hex,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.84),
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _RgbSlider(
            label: 'Red',
            value: _state.red,
            accent: const Color(0xFFEF4444),
            onChanged: _setRed,
          ),
          _RgbSlider(
            label: 'Green',
            value: _state.green,
            accent: const Color(0xFF10B981),
            onChanged: _setGreen,
          ),
          _RgbSlider(
            label: 'Blue',
            value: _state.blue,
            accent: const Color(0xFF3B82F6),
            onChanged: _setBlue,
          ),
          const SizedBox(height: 12),
          Text(
            'Quick Colors',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.95),
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: _colorPresets.map((preset) {
              return _ColorPresetChip(
                preset: preset,
                selected: _isPresetSelected(preset.color),
                onTap: () => _setPresetColor(preset.color),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildPowerTile() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: Colors.white.withValues(alpha: 0.05),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Row(
        children: [
          Icon(
            _state.isOn
                ? Icons.lightbulb_rounded
                : Icons.lightbulb_outline_rounded,
            color: _state.isOn
                ? _effectiveLightColor
                : Colors.white.withValues(alpha: 0.72),
            size: 24,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _state.isOn ? 'Bulb is On' : 'Bulb is Off',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.95),
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
                Text(
                  _isSyncing
                      ? 'Applying changes...'
                      : 'Tap to switch instantly',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.66),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          Switch.adaptive(value: _state.isOn, onChanged: _setPower),
        ],
      ),
    );
  }
}

class _GlassCard extends StatelessWidget {
  const _GlassCard({required this.child, required this.padding});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(26),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
            gradient: LinearGradient(
              colors: [
                const Color(0xFF162032).withValues(alpha: 0.52),
                const Color(0xFF0E1422).withValues(alpha: 0.88),
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: Colors.white.withValues(alpha: 0.06),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: Colors.white.withValues(alpha: 0.84)),
          const SizedBox(height: 4),
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.65),
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.95),
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _RgbSlider extends StatelessWidget {
  const _RgbSlider({
    required this.label,
    required this.value,
    required this.accent,
    required this.onChanged,
  });

  final String label;
  final int value;
  final Color accent;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              label,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.88),
                fontWeight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            Text(
              value.toString(),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.75),
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 6,
            activeTrackColor: accent,
            inactiveTrackColor: Colors.white.withValues(alpha: 0.16),
            thumbColor: Colors.white,
            overlayColor: accent.withValues(alpha: 0.16),
          ),
          child: Slider(
            value: value.toDouble(),
            min: 0,
            max: 255,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

class _ColorPreset {
  const _ColorPreset(this.label, this.color);

  final String label;
  final Color color;
}

class _ColorPresetChip extends StatelessWidget {
  const _ColorPresetChip({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final _ColorPreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color: selected
                ? preset.color.withValues(alpha: 0.28)
                : Colors.white.withValues(alpha: 0.05),
            border: Border.all(
              color: selected
                  ? preset.color.withValues(alpha: 0.95)
                  : Colors.white.withValues(alpha: 0.2),
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: preset.color,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                preset.label,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.95),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
