import 'package:flutter/material.dart';
import '../widgets/custom_joystick.dart';

const Color gameBg = Color(0xFF0B1220);
const Color gamePanel = Color(0xFF151F30);
const Color gameBlue = Color(0xFF38BDF8);
const Color gameMuted = Color(0xFF94A3B8);

class JoystickScreen extends StatefulWidget {
  final VoidCallback onExit;

  const JoystickScreen({
    super.key,
    required this.onExit,
  });

  @override
  State<JoystickScreen> createState() => _JoystickScreenState();
}

class _JoystickScreenState extends State<JoystickScreen> {
  double x = 0;
  double y = 0;
  double speed = 50;
  bool gripperOpen = true;
  bool stopped = false;

  void activateEmergencyStop() {
    setState(() {
      stopped = true;
      x = 0;
      y = 0;
    });
  }

  void resumeControls() {
    setState(() {
      stopped = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final joystickSize = [
            constraints.maxHeight * 0.52,
            constraints.maxWidth * 0.40,
            230.0,
          ].reduce((a, b) => a < b ? a : b);

          return Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 8,
            ),
            child: Row(
              children: [
                // LEFT PANEL

                Expanded(
                  flex: 5,
                  child: Column(
                    children: [
                      Row(
                        children: [
                          IconButton(
                            onPressed: widget.onExit,
                            icon: const Icon(
                              Icons.arrow_back,
                              color: gameBlue,
                            ),
                          ),
                          const Icon(
                            Icons.gamepad,
                            color: gameBlue,
                            size: 27,
                          ),
                          const SizedBox(width: 10),
                          const Text(
                            'MICRO ROBOT',
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 2,
                            ),
                          ),
                          const Spacer(),
                          const Icon(
                            Icons.wifi_off,
                            color: Colors.orange,
                            size: 18,
                          ),
                          const SizedBox(width: 5),
                          const Text(
                            'OFFLINE',
                            style: TextStyle(
                              color: Colors.orange,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),

                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: EdgeInsets.only(left: 12),
                          child: Text(
                            'GAMING CONTROL MODE',
                            style: TextStyle(
                              color: gameMuted,
                              fontSize: 10,
                              letterSpacing: 2,
                            ),
                          ),
                        ),
                      ),

                      const SizedBox(height: 5),

                      const Text(
                        'MOVEMENT CONTROL',
                        style: TextStyle(
                          color: gameBlue,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 2,
                        ),
                      ),

                      Expanded(
                        child: Center(
                          child: SizedBox(
                            width: joystickSize,
                            height: joystickSize,
                            child: CustomJoystick(
                              enabled: !stopped,
                              onChanged: (value) {
                                setState(() {
                                  x = value.dx;
                                  y = value.dy;
                                });
                              },
                            ),
                          ),
                        ),
                      ),

                      Text(
                        'X: ${x.toStringAsFixed(2)}    Y: ${y.toStringAsFixed(2)}',
                        style: const TextStyle(
                          color: gameMuted,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),

                      const SizedBox(height: 5),
                    ],
                  ),
                ),

                const SizedBox(width: 24),

                // RIGHT PANEL

                Expanded(
                  flex: 4,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'ROBOT CONTROLS',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1,
                        ),
                      ),

                      const SizedBox(height: 12),

                      // SPEED CONTROL

                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: gamePanel,
                          borderRadius: BorderRadius.circular(15),
                          border: Border.all(color: Colors.white10),
                        ),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.speed,
                                  color: gameBlue,
                                  size: 20,
                                ),
                                const SizedBox(width: 9),
                                const Expanded(
                                  child: Text(
                                    'MOVEMENT SPEED',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${speed.round()}%',
                                  style: const TextStyle(
                                    color: gameBlue,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(
                              height: 35,
                              child: Slider(
                                value: speed,
                                min: 10,
                                max: 100,
                                divisions: 9,
                                activeColor: gameBlue,
                                onChanged: stopped
                                    ? null
                                    : (value) {
                                        setState(() => speed = value);
                                      },
                              ),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 12),

                      // GRIPPER CONTROL

                      Container(
                        padding: const EdgeInsets.all(13),
                        decoration: BoxDecoration(
                          color: gamePanel,
                          borderRadius: BorderRadius.circular(15),
                          border: Border.all(color: Colors.white10),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'GRIPPER CONTROL',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),

                            const SizedBox(height: 10),

                            Row(
                              children: [
                                Expanded(
                                  child: _button(
                                    'OPEN',
                                    Icons.open_in_full,
                                    gripperOpen,
                                    !stopped,
                                    () {
                                      setState(() {
                                        gripperOpen = true;
                                      });
                                    },
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: _button(
                                    'CLOSE',
                                    Icons.close_fullscreen,
                                    !gripperOpen,
                                    !stopped,
                                    () {
                                      setState(() {
                                        gripperOpen = false;
                                      });
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 12),

                      // STOP BUTTON

                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton.icon(
                          onPressed:
                              stopped ? resumeControls : activateEmergencyStop,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: stopped
                                ? Colors.green.shade800
                                : Colors.red.shade800,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          icon: Icon(
                            stopped ? Icons.play_arrow : Icons.emergency,
                          ),
                          label: Text(
                            stopped ? 'RESUME CONTROLS' : 'EMERGENCY STOP',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),

                      if (stopped)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Text(
                            'CONTROLS LOCKED · EMERGENCY STOP ACTIVE',
                            style: TextStyle(
                              color: Colors.redAccent,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _button(
    String label,
    IconData icon,
    bool active,
    bool enabled,
    VoidCallback onTap,
  ) {
    return ElevatedButton(
      onPressed: enabled ? onTap : null,
      style: ElevatedButton.styleFrom(
        backgroundColor: active
            ? gameBlue.withValues(alpha: 0.18)
            : const Color(0xFF202C3D),
        foregroundColor: active ? gameBlue : Colors.white70,
        padding: const EdgeInsets.symmetric(vertical: 11),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      ),
      child: Column(
        children: [
          Icon(icon, size: 18),
          const SizedBox(height: 3),
          Text(
            label,
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}
