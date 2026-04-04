import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;

const String _baseUrl = String.fromEnvironment(
  'BASE_URL',
  defaultValue: 'http://192.168.29.194:3005',
);

const Duration _statusPollingInterval = Duration(milliseconds: 500);
const List<Duration> _pollingTimings = <Duration>[_statusPollingInterval];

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
        scaffoldBackgroundColor: const Color(0xFF070B12),
        textTheme: GoogleFonts.spaceGroteskTextTheme(),
      ),
      home: const BulbControllerPage(),
    );
  }
}

class BulbControllerPage extends StatefulWidget {
  const BulbControllerPage({super.key});

  @override
  State<BulbControllerPage> createState() => _BulbControllerPageState();
}

class _BulbControllerPageState extends State<BulbControllerPage>
    with SingleTickerProviderStateMixin {
  bool _isOn = false;
  bool _isOnline = true;
  bool _isBootstrapping = true;
  bool _isPosting = false;
  bool _isFetching = false;
  Timer? _pollTimer;

  late final AnimationController _glowPulseController;

  @override
  void initState() {
    super.initState();
    _glowPulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1700),
      lowerBound: 0.97,
      upperBound: 1.03,
    )..repeat(reverse: true);
    _loadStatus(showLoader: true);
    _pollTimer = Timer.periodic(_statusPollingInterval, (_) => _loadStatus());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _glowPulseController.dispose();
    super.dispose();
  }

  Future<void> _loadStatus({bool showLoader = false}) async {
    if (_isFetching || _isPosting) {
      return;
    }

    if (showLoader && mounted) {
      setState(() {
        _isBootstrapping = true;
      });
    }

    _isFetching = true;

    try {
      final uri = Uri.parse('$_baseUrl/bulb/status');
      final response = await http.get(uri).timeout(const Duration(seconds: 4));

      if (response.statusCode != 200) {
        throw Exception('Unexpected status: ${response.statusCode}');
      }

      final Map<String, dynamic> jsonBody =
          jsonDecode(response.body) as Map<String, dynamic>;
      final status = (jsonBody['status'] ?? 'off').toString().toLowerCase();

      if (!mounted) {
        return;
      }

      setState(() {
        _isOn = status == 'on';
        _isOnline = true;
        _isBootstrapping = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isOnline = false;
        _isBootstrapping = false;
      });
    } finally {
      _isFetching = false;
    }
  }

  Future<void> _updateStatus(bool next) async {
    if (_isPosting || _isBootstrapping) {
      return;
    }

    final previous = _isOn;
    setState(() {
      _isOn = next;
      _isPosting = true;
    });

    try {
      final uri = Uri.parse('$_baseUrl/bulb/status');
      final response = await http
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'status': next ? 'on' : 'off'}),
          )
          .timeout(const Duration(seconds: 4));

      if (response.statusCode != 200) {
        if (!mounted) {
          return;
        }
        setState(() {
          _isOn = previous;
          _isOnline = true;
        });
      } else {
        if (!mounted) {
          return;
        }
        setState(() {
          _isOnline = true;
        });
      }
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isOn = previous;
        _isOnline = false;
      });
    } finally {
      if (mounted) {
        setState(() {
          _isPosting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.of(context).size;
    final bulbSize = (screen.width * 0.56).clamp(170.0, 260.0);
    final glowOn = _isOn && _isOnline;

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF060B14), Color(0xFF0A1320), Color(0xFF070A11)],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: SafeArea(
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: Center(
                    child: AnimatedOpacity(
                      opacity: glowOn ? 1 : 0,
                      duration: const Duration(milliseconds: 1200),
                      curve: const Cubic(0.4, 0, 0.2, 1),
                      child: Container(
                        width: screen.width,
                        height: screen.width,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: RadialGradient(
                            colors: [
                              Color.fromRGBO(255, 255, 255, 0.00),
                              Colors.transparent,
                            ],
                            stops: [0, 0.1],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 22),
                child: Column(
                  children: [
                    SizedBox(
                      height: 30,
                      child: AnimatedOpacity(
                        opacity: _isOnline ? 0 : 1,
                        duration: const Duration(milliseconds: 250),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            color: const Color(
                              0xFFEF4444,
                            ).withValues(alpha: 0.2),
                            border: Border.all(
                              color: const Color(
                                0xFFEF4444,
                              ).withValues(alpha: 0.45),
                            ),
                          ),
                          child: Text(
                            'Offline',
                            style: GoogleFonts.spaceGrotesk(
                              color: const Color(0xFFFFB4B4),
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const Spacer(),
                    AnimatedBuilder(
                      animation: _glowPulseController,
                      builder: (context, child) {
                        return AnimatedScale(
                          duration: const Duration(milliseconds: 600),
                          curve: Curves.easeOutCubic,
                          scale: glowOn ? _glowPulseController.value : 1,
                          child: SizedBox(
                            width: bulbSize,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                TweenAnimationBuilder<double>(
                                  tween: Tween<double>(
                                    begin: 0,
                                    end: glowOn ? 1 : 0,
                                  ),
                                  duration: const Duration(milliseconds: 650),
                                  curve: Curves.easeInOut,
                                  builder: (context, intensity, child) {
                                    final blurSigma = 999999999.9;
                                    final glowAlpha = 0.0;

                                    return Opacity(
                                      opacity: intensity,
                                      child: ImageFiltered(
                                        imageFilter: ImageFilter.blur(
                                          sigmaX: blurSigma,
                                          sigmaY: blurSigma,
                                        ),
                                        child: ColorFiltered(
                                          colorFilter: ColorFilter.mode(
                                            Colors.white.withValues(
                                              alpha: glowAlpha,
                                            ),
                                            BlendMode.srcATop,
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
                                Image.asset(
                                  'assets/bulb.png',
                                  width: bulbSize,
                                  fit: BoxFit.contain,
                                ),
                                AnimatedOpacity(
                                  duration: const Duration(milliseconds: 600),
                                  curve: Curves.easeInOut,
                                  opacity: glowOn ? 1 : 0,
                                  child: Image.asset(
                                    'assets/bulb_glowing.png',
                                    width: bulbSize,
                                    fit: BoxFit.contain,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    const Spacer(),
                    _PowerButton(
                      loading: _isPosting || _isBootstrapping,
                      isOn: _isOn,
                      onPressed: () => _updateStatus(!_isOn),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PowerButton extends StatelessWidget {
  const _PowerButton({
    required this.loading,
    required this.isOn,
    required this.onPressed,
  });

  final bool loading;
  final bool isOn;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final label = loading
        ? 'Updating...'
        : isOn
        ? 'Turn off'
        : 'Turn on';

    return SizedBox(
      width: double.infinity,
      height: 62,
      child: ElevatedButton(
        onPressed: loading ? null : onPressed,
        style: ElevatedButton.styleFrom(
          elevation: 0,
          backgroundColor: const Color(0xFF1E7FE9),
          disabledBackgroundColor: const Color(
            0xFF1E7FE9,
          ).withValues(alpha: 0.65),
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          child: loading
              ? const SizedBox(
                  key: ValueKey<String>('loading'),
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                  ),
                )
              : Text(
                  label,
                  key: ValueKey<String>(label),
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.1,
                  ),
                ),
        ),
      ),
    );
  }
}
